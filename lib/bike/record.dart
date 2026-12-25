import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/files.dart';
import '../core/bridge/api/route.dart';
import '../core/clock.dart';
import '../core/db/db.dart';
import '../core/folder.dart';
import '../core/lines.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/running.dart';
import '../core/settings.dart';
import '../core/steps.dart';
import '../core/words/words.dart';
import 'sensors.dart';

/// Whether it pauses when one stands.
const autoPause = Setting('record.pause', true);

/// Fewer places, so that one charge lasts for days.
const longRecord = Setting('record.long', false);

/// `bike` or `walk`, as the last time.
const recordBy = Setting('record.by', 'bike');

/// One second of a ride.
class Sample {
  const Sample(this.at, this.when, {this.height, this.speed = -1, this.heart = 0, this.power = 0, this.cadence = 0});
  final Point at;
  final int when;
  final double? height;

  /// Metres a second, less than 0 when it is not known.
  final double speed;
  final int heart, power, cadence;

  /// A line in the journal. `-` alone is a break.
  String write() =>
      '${at.$1.toStringAsFixed(6)},${at.$2.toStringAsFixed(6)},$when,${height?.toStringAsFixed(1) ?? ''},'
      '${speed.toStringAsFixed(1)},$heart,$power,$cadence';
  static Sample? read(String l) {
    final p = l.split(',');
    if (p.length < 8) return null;
    final lon = double.tryParse(p[0]), lat = double.tryParse(p[1]), when = int.tryParse(p[2]);
    if (lon == null || lat == null || when == null) return null;
    int n(int i) => int.tryParse(p[i]) ?? 0;
    return Sample(
      (lon, lat),
      when,
      height: double.tryParse(p[3]),
      speed: double.tryParse(p[4]) ?? -1,
      heart: n(5),
      power: n(6),
      cadence: n(7),
    );
  }
}

/// The sums of a ride. They grow with each second and are never counted again from the start.
class Sums {
  double metres = 0, climb = 0, descent = 0, fastest = 0;
  int moving = 0;

  /// Seconds for each whole kilometre (or mile).
  final List<int> splits = [];
  double each = 1000;
  int _splitFrom = 0;
  double? _low, _high, _calm;
  int _hearts = 0, _heartSum = 0, _powers = 0, _powerSum = 0, topHeart = 0;

  int? get heart => _hearts == 0 ? null : (_heartSum / _hearts).round();
  int? get power => _powers == 0 ? null : (_powerSum / _powers).round();
  double get mean => moving == 0 ? 0 : metres / moving;

  /// The kilometre that runs: its metres and seconds.
  (double, int) get running => (metres - splits.length * each, moving - _splitFrom);

  void add(Sample? before, Sample s) {
    if (s.heart > 0) {
      _hearts++;
      _heartSum += s.heart;
      topHeart = math.max(topHeart, s.heart);
    }
    if (s.power > 0) {
      _powers++;
      _powerSum += s.power;
    }
    if (s.height case final h?) _climb(h);
    if (before == null) return;
    metres += metresBetween(before.at, s.at);
    moving += math.max(0, s.when - before.when);
    if (s.speed > fastest) fastest = s.speed;
    while (metres >= (splits.length + 1) * each) {
      splits.add(moving - _splitFrom);
      _splitFrom = moving;
    }
  }

  /// Satellites are not sure of heights: they are calmed first, and only what goes up or down by more than 4 m counts.
  void _climb(double raw) {
    final h = _calm = _calm == null ? raw : _calm! + (raw - _calm!) * 0.12;
    final low = _low = _low == null ? h : math.min(_low!, h), high = _high = _high == null ? h : math.max(_high!, h);
    if (h - low > 4) {
      climb += h - low;
      _low = _high = h;
    } else if (high - h > 4) {
      descent += high - h;
      _low = _high = h;
    }
  }
}

enum Recording { off, on, held, still }

class RecordView {
  const RecordView({this.now = Recording.off, this.parts = const [], this.since = 0, this.version = 0, this.kept = ''});
  final Recording now;

  /// The ride, a new part after each break.
  final List<List<Sample>> parts;
  final int since, version;

  /// The number of the last one that was finished.
  final String kept;
  Sample? get last => parts.lastOrNull?.lastOrNull;
  bool get empty => parts.every((p) => p.length < 2);
  RecordView copy({Recording? now, List<List<Sample>>? parts, int? since, String? kept}) => RecordView(
    now: now ?? this.now,
    parts: parts ?? this.parts,
    since: since ?? this.since,
    version: version + 1,
    kept: kept ?? this.kept,
  );
}

final recordProvider = NotifierProvider<Record, RecordView>(Record.new);

/// Records a ride or a walk. Each second goes into a file at once, so nothing is lost when the phone goes off. It pauses by
/// itself while one stands, and goes on when one moves.
class Record extends Notifier<RecordView> {
  static File get journal => Folder.file('record/now.csv');
  static Directory get tracks => Folder.folder('tracks');
  Sums sums = Sums();

  final _wait = StringBuffer();
  Future<void> _writes = Future.value();
  Here? _stood;
  int _standing = 0;

  T _get<T extends Object>(Setting<T> s) => ref.read(settingsProvider.notifier).get(s);

  @override
  RecordView build() {
    ref.listen(meProvider.select((m) => m.here), (_, h) {
      if (h != null) _here(h);
    });
    return const RecordView();
  }

  Sums _new() => Sums()..each = ref.read(amountsProvider).miles ? 1609.344 : 1000;

  Future<void> start() async {
    if (state.now != Recording.off) return resume();
    sums = _new();
    await _write('${_get(recordBy)},${Clock.unix}', fresh: true);
    state = RecordView(now: Recording.on, parts: [<Sample>[]], since: Clock.unix);
    _run();
    final h = ref.read(meProvider).here;
    if (h != null && !h.old && !h.rough) _here(h);
  }

  void _run() {
    _stood = null;
    // For days on one charge: a place every now and then instead of one each second.
    final long = ref.read(settingsProvider.notifier).get(longRecord);
    ref.read(meProvider.notifier).need(this, long ? Need.quiet : Need.guide);
    ref.read(sensorsProvider.notifier).join();
    if (_get(recordBy) == 'walk') ref.read(stepLearnerProvider).start();
    _tell();
  }

  /// A break that the person makes.
  void hold() {
    if (state.now == Recording.off) return;
    _break();
    state = state.copy(now: Recording.held);
    ref.read(meProvider.notifier).done(this);
    ref.read(stepLearnerProvider).stop();
    _tell();
  }

  void resume() {
    if (state.now == Recording.off) return;
    state = state.copy(now: Recording.on);
    _run();
  }

  void _break() {
    if (state.parts.isEmpty || state.parts.last.isEmpty) return;
    _write('-');
    state = state.copy(parts: [...state.parts, <Sample>[]]);
  }

  /// Everything that waits goes in one piece, and is on the disk when this ends.
  Future<void> _write(String line, {bool fresh = false}) {
    if (fresh) _wait.clear();
    _wait.writeln(line);
    return _writes = _writes.then((_) async {
      if (_wait.isEmpty) return;
      final text = '$_wait';
      _wait.clear();
      try {
        if (fresh) await journal.parent.create(recursive: true);
        await journal.writeAsString(text, mode: fresh ? FileMode.write : FileMode.append, flush: true);
      } on Object catch (e) {
        Log.warn('record', e);
      }
    });
  }

  void _here(Here h) {
    final v = state;
    if (v.now != Recording.on && v.now != Recording.still) return;
    if (h.off > 40) return; // a guess of the place would draw a zigzag
    final last = v.last;
    if (last != null && h.when.round() <= last.when) return;
    if (_get(autoPause) && _stands(h)) return;
    final t = ref.read(sensorsProvider);
    final s = Sample(
      h.at,
      h.when.round(),
      height: h.height,
      speed: h.speed,
      heart: t.heart ?? 0,
      power: t.power ?? 0,
      cadence: t.cadence ?? 0,
    );
    final part = v.parts.last;
    sums.add(part.lastOrNull, s);
    part.add(s);
    _write(s.write());
    state = v.copy(now: Recording.on);
    if (part.length % 5 == 0) _tell();
  }

  /// Ten seconds within 8 m are a stand. It ends 12 m from there.
  bool _stands(Here h) {
    final from = _stood;
    if (state.now == Recording.still) {
      if (from != null && metresBetween(from.at, h.at) < 12 && h.speed < 1.2) return true;
      _stood = h;
      _standing = h.when.round();
      return false;
    }
    if (from == null || metresBetween(from.at, h.at) > 8) {
      _stood = h;
      _standing = h.when.round();
      return false;
    }
    if (h.when - _standing < 10) return false;
    _break();
    state = state.copy(now: Recording.still);
    _tell();
    return true;
  }

  void _tell() {
    final m = ref.read(amountsProvider);
    final title = switch (state.now) {
      Recording.held => w('Recording is on hold'),
      Recording.still => w('Waiting until you move'),
      _ => w('Recording'),
    };
    final text = '${m.way(sums.metres)}, ${m.time(sums.moving.toDouble())}';
    state.now == Recording.off ? Running.off(this) : Running.on(this, title: title, text: text);
  }

  /// Goes on with a recording that was open when the app went away. It is on hold then, and the person decides.
  Future<bool> goOn() async {
    if (state.now != Recording.off || !journal.existsSync()) return false;
    try {
      final l = await journal.readAsLines();
      final head = l.isEmpty ? const <String>[] : l.first.split(',');
      final parts = <List<Sample>>[[]];
      sums = _new();
      for (final x in l.skip(1)) {
        if (x == '-') {
          if (parts.last.isNotEmpty) parts.add([]);
          continue;
        }
        final s = Sample.read(x); // the last line may be half
        if (s == null) continue;
        sums.add(parts.last.lastOrNull, s);
        parts.last.add(s);
      }
      if (parts.every((p) => p.length < 2)) {
        await _forget();
        return false;
      }
      if (head.isNotEmpty) ref.read(settingsProvider.notifier).put(recordBy, head.first);
      if (parts.last.isNotEmpty) parts.add([]);
      await _write('-');
      state = RecordView(
        now: Recording.held,
        parts: parts,
        since: int.tryParse(head.elementAtOrNull(1) ?? '') ?? parts.first.first.when,
      );
      return true;
    } on Object catch (e) {
      Log.warn('record', e);
      return false;
    }
  }

  Future<void> _forget() async {
    _wait.clear();
    await _writes;
    if (journal.existsSync()) await journal.delete();
  }

  void _off() {
    ref.read(meProvider.notifier).done(this);
    ref.read(sensorsProvider.notifier).leave();
    ref.read(stepLearnerProvider).stop();
    Running.off(this);
  }

  /// Throws the ride away.
  Future<void> drop() async {
    _off();
    await _forget();
    sums = _new();
    state = const RecordView();
  }

  /// Ends it and keeps it: a row with what the lists show, and a GPX file with every second.
  Future<String?> finish(String name) async {
    final v = state;
    if (v.now == Recording.off) return null;
    if (v.empty) {
      await drop();
      return null;
    }
    // Nothing is written any more, and a second tap does not keep it twice.
    if (_ending) return null;
    _ending = true;
    try {
      return await _finish(name, v);
    } finally {
      _ending = false;
    }
  }

  bool _ending = false;

  Future<String?> _finish(String name, RecordView v) async {
    state = v.copy(now: Recording.held);
    _off();
    final parts = [
      for (final p in v.parts)
        if (p.length > 1) p,
    ];
    final id = Db.newId(), first = parts.first.first;
    final layer = await layerOf(name, parts);
    await Folder.write(File('${tracks.path}/$id.gpx'), await layer.write(form: YfFileForm.gpx));
    await ref
        .read(dbProvider)
        .put(
          Table.tracks,
          {
            'name': name,
            'when': v.since,
            'metres': sums.metres,
            'seconds': sums.moving,
            'climb': sums.climb,
            'fastest': sums.fastest,
            'heart': ?sums.heart,
            'power': ?sums.power,
            'splits': sums.splits,
            'by': _get(recordBy),
            'file': '$id.gpx',
            'line': packLine([
              for (final p in parts)
                for (final s in p) s.at,
            ]),
          },
          id: id,
          lon: first.at.$1,
          lat: first.at.$2,
        );
    await _forget();
    state = RecordView(kept: id);
    return id;
  }

  static Future<YfLayer> layerOf(String name, List<List<Sample>> parts) => YfLayer.make(
    name: name,
    marks: const [],
    lines: [
      YfFileLine(
        name: name,
        text: '',
        color: '',
        isPlan: false,
        parts: [
          for (final p in parts)
            [
              for (final s in p)
                YfTrackStep(
                  lon: s.at.$1,
                  lat: s.at.$2,
                  height: s.height,
                  when: s.when,
                  heart: s.heart.clamp(0, 255),
                  cadence: s.cadence.clamp(0, 255),
                  power: s.power.clamp(0, 65534),
                ),
            ],
        ],
      ),
    ],
  );

  /// The way that was done so far, backwards.
  List<Point> get back => [
    for (final p in state.parts.reversed)
      for (final s in p.reversed) s.at,
  ];

  YfBy get by => _get(recordBy) == 'walk' ? YfBy.walk : YfBy.bike;
}
