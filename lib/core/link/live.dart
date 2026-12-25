import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge/api/link.dart';
import '../clock.dart';
import '../location.dart';
import '../log.dart';
import '../net/client.dart';
import '../net/relays.dart';
import '../point.dart';
import '../running.dart';
import '../settings.dart';
import '../spot.dart';
import '../words/words.dart';

/// Where you go and when you are there, said by guidance. Who sees your way home sees this too.
class Goal {
  const Goal(this.to, this.arrive);
  final Spot to;

  /// Unix seconds.
  final int arrive;
}

class GoalNow extends Notifier<Goal?> {
  @override
  Goal? build() => null;
  void put(Goal? g) => state = g;
}

final goalProvider = NotifierProvider<GoalNow, Goal?>(GoalNow.new);

/// What a room is for.
enum RoomFor { place, walk, meet, draw }

/// A room that people with the link share. It ends by itself.
@immutable
class LiveRoom {
  const LiveRoom({
    required this.secret,
    required this.writer,
    required this.until,
    this.what = RoomFor.place,
    this.shows = true,
    this.mine = true,
    this.arrival = false,
    this.title = '',
    this.spot,
    this.at = 0,
  });

  factory LiveRoom.fromJson(Map<String, Object?> j) => LiveRoom(
    secret: '${j['s']}',
    writer: '${j['w']}',
    until: (j['u'] as num?)?.toInt() ?? 0,
    what: RoomFor.values.asNameMap()[j['f']] ?? RoomFor.place,
    shows: j['m'] != false,
    mine: j['o'] != false,
    arrival: j['a'] == true,
    title: j['t'] as String? ?? '',
    spot: j['p'] is Map ? Spot.fromJson((j['p']! as Map).cast<String, Object?>()) : null,
    at: (j['i'] as num?)?.toInt() ?? 0,
  );

  Map<String, Object?> toJson() => {
    's': secret,
    'w': writer,
    'u': until,
    'f': what.name,
    'm': shows,
    'o': mine,
    if (arrival) 'a': true,
    if (title.isNotEmpty) 't': title,
    if (spot != null) 'p': spot!.toJson(),
    if (at > 0) 'i': at,
  };

  /// What the link holds after `#`. Whoever has it can read, nobody else.
  final String secret;

  /// Signs what this device says in this room.
  final String writer;

  /// Unix seconds.
  final int until;
  final RoomFor what;

  /// Whether the others see where this device is.
  final bool shows;

  /// Made on this device.
  final bool mine;

  /// Ends when you are there.
  final bool arrival;
  final String title;

  /// Where one meets, or where the walk goes.
  final Spot? spot;

  /// When one meets, Unix seconds.
  final int at;

  static const page = 'https://qa-p1.github.io/yfgo/live/';
  String get link => '$page#$secret';

  LiveRoom copy({int? until, bool? shows, String? title, Spot? spot, int? at}) => LiveRoom(
    secret: secret,
    writer: writer,
    until: until ?? this.until,
    what: what,
    shows: shows ?? this.shows,
    mine: mine,
    arrival: arrival,
    title: title ?? this.title,
    spot: spot ?? this.spot,
    at: at ?? this.at,
  );
}

/// The secret of a link, or of the code alone. Null when it is none.
String? secretOf(String text) =>
    RegExp(r'(?:/live/?|yfgo://live/?)#([A-Za-z0-9_-]{22,64})').firstMatch(text.trim())?[1];

/// Somebody in a room, as they said it last.
@immutable
class Someone {
  const Someone({
    required this.author,
    this.name = '',
    this.at,
    this.when = 0,
    this.off = 0,
    this.heading = -1,
    this.speed = 0,
    this.to = '',
    this.arrive = 0,
    this.state = '',
    this.lines = const [],
    this.left = false,
  });

  /// Null for what makes no sense.
  static Someone? read(YfHeard h) {
    try {
      final j = jsonDecode(h.text) as Map, p = j['p'] as List?;
      Point? point(Object? x) {
        if (x is! List || x.length < 2) return null;
        final lon = (x[0] as num).toDouble(), lat = (x[1] as num).toDouble();
        return lon.abs() <= 180 && lat.abs() <= 90 ? (lon, lat) : null;
      }

      String text(Object? x) {
        final s = '${x ?? ''}';
        return s.length > 80 ? s.substring(0, 80) : s;
      }

      return Someone(
        author: h.author,
        name: text(j['n']),
        at: point(p),
        when: (j['t'] as num?)?.toInt() ?? h.at,
        off: (j['o'] as num?)?.toDouble() ?? 0,
        heading: (j['h'] as num?)?.toDouble() ?? -1,
        speed: (j['s'] as num?)?.toDouble() ?? 0,
        to: text(j['to']),
        arrive: (j['e'] as num?)?.toInt() ?? 0,
        state: text(j['st']),
        left: j['end'] == true,
        lines: [
          for (final l in (j['d'] as List?)?.take(200) ?? const <Object?>[])
            if (l is List) [for (final x in l.take(500)) ?point(x)],
        ],
      );
    } on Object {
      return null;
    }
  }

  final String author, name, to, state;
  final Point? at;
  final int when, arrive;
  final double off, heading, speed;
  final List<List<Point>> lines;

  /// Said goodbye.
  final bool left;

  bool get old => Clock.unix - when > 180;
  String get says => name.isEmpty ? w('Somebody') : name;
}

/// Everything that is shared now.
@immutable
class Live {
  const Live({this.rooms = const [], this.people = const {}, this.there = false});
  final List<LiveRoom> rooms;

  /// By the secret of the room, the others only.
  final Map<String, List<Someone>> people;

  /// Whether a relay answers.
  final bool there;

  LiveRoom? room(String secret) => rooms.where((r) => r.secret == secret).firstOrNull;
  List<Someone> of(String secret) => people[secret] ?? const [];
  Live copy({List<LiveRoom>? rooms, Map<String, List<Someone>>? people, bool? there}) =>
      Live(rooms: rooms ?? this.rooms, people: people ?? this.people, there: there ?? this.there);
}

/// The name that others see.
const liveName = Setting('live.name', '');
const _rooms = Setting<List<Object?>>('live.rooms', []);

final liveProvider = NotifierProvider<LiveNow, Live>(LiveNow.new);

/// Shares where you are with the people who have the link, and hears where they are. Everything is sealed on this device.
class LiveNow extends Notifier<Live> {
  Relays? _relays;
  final Map<String, YfRoom> _keys = {};

  /// Our own lines on the map, by room.
  final Map<String, List<List<Point>>> _lines = {};
  final Map<String, String> _states = {};
  Timer? _beat;
  int _said = 0;
  Point? _saidAt;
  static final _dice = math.Random.secure();
  static Uint8List dice(int n) => Uint8List.fromList([for (var i = 0; i < n; i++) _dice.nextInt(256)]);
  static String newSecret([int bytes = 16]) => yfSecret(dice: dice(bytes));

  @override
  Live build() {
    ref.onDispose(() {
      _beat?.cancel();
      _relays?.close();
      Running.off(this);
    });
    ref.listen(meProvider.select((m) => m.here), (_, _) => _moved());
    ref.listen(goalProvider, (a, b) => (a == null) != (b == null) ? say() : null);
    ref.listen(settingsProvider.select((s) => Settings.read(s, onlyOffline)), (_, off) {
      if (state.rooms.isEmpty) return;
      _relays?.close();
      _relays = null;
      if (!off) state.rooms.forEach(_enter);
    });
    // Rooms that ran when the app was closed go on. What is over is over.
    final l = [
      for (final j in ref.read(settingsProvider.notifier).get(_rooms))
        if (j is Map) LiveRoom.fromJson(j.cast<String, Object?>()),
    ].where((r) => r.until > Clock.unix).toList();
    if (l.isNotEmpty) Future.microtask(() => _go(l));
    return Live(rooms: l);
  }

  void _go(List<LiveRoom> l) {
    if (!ref.mounted) return;
    l.forEach(_enter);
    _run();
    say();
  }

  void _keep() => ref.read(settingsProvider.notifier).put(_rooms, [for (final r in state.rooms) r.toJson()]);

  /// Opens a room of your own. It is shared with whoever gets the link.
  LiveRoom start({
    required Duration time,
    RoomFor what = RoomFor.place,
    bool arrival = false,
    String title = '',
    Spot? spot,
    int at = 0,
    bool shows = true,
  }) {
    final r = LiveRoom(
      secret: newSecret(),
      writer: newSecret(32),
      until: Clock.unix + time.inSeconds,
      what: what,
      arrival: arrival,
      title: title,
      spot: spot,
      at: at,
      shows: shows,
    );
    _add(r);
    return r;
  }

  /// Enters the room of a link. You see the others, and they see you only when you say so.
  LiveRoom? join(String text) {
    final s = secretOf(text);
    if (s == null || YfRoom.open(secret: s) == null) return null;
    final old = state.room(s);
    if (old != null) return old;
    final r = LiveRoom(secret: s, writer: newSecret(32), until: Clock.unix + 86400, shows: false, mine: false);
    _add(r);
    return r;
  }

  void _add(LiveRoom r) {
    state = state.copy(rooms: [...state.rooms, r]);
    _keep();
    _enter(r);
    _run();
    say();
  }

  void change(LiveRoom r) {
    state = state.copy(rooms: [for (final x in state.rooms) x.secret == r.secret ? r : x]);
    _keep();
    _run();
    say();
  }

  /// Leaves a room and says so, so that nobody waits for a dot that never moves.
  void stop(String secret, {String last = ''}) {
    final r = state.room(secret);
    if (r == null) return;
    _states[secret] = last;
    if (r.shows || r.mine) _give(r, end: true);
    final key = _keys.remove(secret);
    // The goodbye needs a moment on its way.
    if (key != null)
      Timer(
        const Duration(seconds: 2),
        () => ref.mounted && state.room(secret) == null ? _relays?.leave(key.tag()) : null,
      );
    state = state.copy(
      rooms: [
        for (final x in state.rooms)
          if (x.secret != secret) x,
      ],
      people: {...state.people}..remove(secret),
    );
    _lines.remove(secret);
    _states.remove(secret);
    _keep();
    _run();
  }

  void _enter(LiveRoom r) {
    final key = _keys[r.secret] ??= YfRoom.open(secret: r.secret)!;
    final relays = _relays ??= Relays(ref.read(clientProvider))
      ..changed = () {
        if (ref.mounted) state = state.copy(there: _relays?.there ?? false);
      };
    relays.listen(key.tag(), (e) => _heard(r.secret, key, e));
  }

  void _heard(String secret, YfRoom key, String event) {
    if (!ref.mounted || state.room(secret) == null) return;
    final h = key.read(event: event), s = h == null ? null : Someone.read(h), room = state.room(secret)!;
    if (h == null || s == null || h.author == _own(room)) return;
    final before = state.of(secret), had = before.where((x) => x.author == s.author).firstOrNull;
    // Relays may say an old word after a new one.
    if (had != null && had.when > s.when) return;
    final l = [
      for (final x in before)
        if (x.author != s.author) x,
      if (!s.left) s,
    ]..sort((a, b) => a.says.compareTo(b.says));
    state = state.copy(people: {...state.people, secret: l.take(50).toList()});
    _about(room, h.text);
  }

  /// What the room is about comes from the one who made it.
  void _about(LiveRoom r, String text) {
    if (r.mine) return;
    try {
      final j = (jsonDecode(text) as Map)['r'];
      if (j is! Map) return;
      final n = LiveRoom.fromJson({
        ...j.cast<String, Object?>(),
        's': r.secret,
        'w': r.writer,
        'm': r.shows,
        'o': false,
      });
      if (jsonEncode(n.toJson()) == jsonEncode(r.toJson()) || n.until > Clock.unix + 8 * 86400) return;
      state = state.copy(rooms: [for (final x in state.rooms) x.secret == r.secret ? n : x]);
      _keep();
    } on Object catch (e) {
      Log.warn('live', e);
    }
  }

  final Map<String, String> _names = {};

  /// The number under which this device is known in a room, read back from the first message that was sealed.
  String? _own(LiveRoom r) => _names[r.secret] ??= () {
    final k = _keys[r.secret], e = k?.write(writer: r.writer, dice: dice(44), at: 1, until: 2, text: '');
    return e == null ? '' : '${(jsonDecode(e) as Map)['pubkey']}';
  }();

  /// `ok`, `asked`, `no answer`, `there`: how the walk goes.
  void feel(String secret, String how) {
    if (_states[secret] == how) return;
    _states[secret] = how;
    say();
  }

  void draw(String secret, List<List<Point>> lines) {
    _lines[secret] = lines;
    say();
  }

  List<List<Point>> drawn(String secret) => _lines[secret] ?? const [];

  void _give(LiveRoom r, {bool end = false}) {
    final key = _keys[r.secret], relays = _relays;
    if (key == null || relays == null) return;
    final here = ref.read(meProvider).here, goal = ref.read(goalProvider), now = Clock.unix;
    double five(double x) => (x * 1e5).round() / 1e5;
    List<double> point(Point p) => [five(p.$1), five(p.$2)];
    final name = ref.read(settingsProvider.notifier).get(liveName), lines = _lines[r.secret] ?? const [];
    final text = jsonEncode({
      'v': 1,
      'n': name,
      't': r.shows && !end && here != null ? here.when.round() : now,
      if (end) 'end': true,
      if (r.shows && !end && here != null) ...{
        'p': point(here.at),
        'o': here.off.round(),
        if (here.speed > 0.5) 's': (here.speed * 10).round() / 10,
        if (here.heading >= 0) 'h': here.heading.round(),
        if (goal != null) ...{'to': goal.to.title, 'e': goal.arrive},
      },
      if ((_states[r.secret] ?? '').isNotEmpty) 'st': _states[r.secret],
      if (lines.isNotEmpty) 'd': [for (final l in lines) l.map(point).toList()],
      if (r.mine)
        'r': r.toJson()
          ..remove('s')
          ..remove('w'),
    });
    final e = key.write(writer: r.writer, dice: dice(44), at: now, until: r.until + 300, text: text);
    if (e != null) relays.give(key.tag(), e);
  }

  /// Says to every room how it is now.
  void say() {
    if (!ref.mounted) return;
    _said = Clock.unix;
    _saidAt = ref.read(meProvider).at;
    for (final r in state.rooms) {
      if (r.shows || r.mine || (_lines[r.secret]?.isNotEmpty ?? false)) _give(r);
    }
  }

  /// While you move every five seconds at most, and once a minute when you stand.
  void _moved() {
    if (state.rooms.isEmpty) return;
    final at = ref.read(meProvider).at, last = _saidAt;
    if (at == null) return;
    for (final r in [...state.rooms]) {
      final to = r.spot ?? (r.arrival ? ref.read(goalProvider)?.to : null);
      if (r.arrival && to != null && metresBetween(at, to.at) < 60) {
        arrived.value = r;
        stop(r.secret, last: 'there');
      }
    }
    final wait = Clock.unix - _said;
    if (wait >= 60 || wait >= 5 && (last == null || metresBetween(last, at) > 12)) say();
  }

  /// The room that ended just now because you are there.
  static final ValueNotifier<LiveRoom?> arrived = ValueNotifier(null);

  void _run() {
    final shares = state.rooms.where((r) => r.shows).toList();
    final me = ref.read(meProvider.notifier);
    if (state.rooms.isEmpty) {
      _beat?.cancel();
      _beat = null;
    } else {
      _beat ??= Timer.periodic(const Duration(seconds: 10), (_) => _tick());
    }
    if (shares.isEmpty) {
      me.done(this);
      Running.off(this);
    } else {
      me.need(this, Need.guide);
      Running.on(this, title: w('Others see where you are'), text: w('yfgo ends it by itself. Open it to stop now.'));
    }
  }

  void _tick() {
    for (final r in [...state.rooms]) {
      if (r.until <= Clock.unix) stop(r.secret);
    }
    if (state.rooms.isNotEmpty && Clock.unix - _said >= 60) say();
  }
}
