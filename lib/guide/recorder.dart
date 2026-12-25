import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';
import '../core/folder.dart';
import '../core/location.dart';
import '../core/log.dart';

/// One short film of the ring.
class Clip {
  const Clip(this.file, this.from);
  final File file;
  final int from;
}

class RecorderView {
  const RecorderView({this.camera, this.on = false, this.clips = const [], this.failed = false, this.kept = 0});
  final CameraController? camera;
  final bool on, failed;

  /// The ring: the last minutes, the oldest first.
  final List<Clip> clips;

  /// How many films lie in the folder.
  final int kept;

  RecorderView copy({CameraController? camera, bool? on, List<Clip>? clips, bool? failed, int? kept}) => RecorderView(
    camera: camera ?? this.camera,
    on: on ?? this.on,
    clips: clips ?? this.clips,
    failed: failed ?? this.failed,
    kept: kept ?? this.kept,
  );
}

final recorderProvider = NotifierProvider<Recorder, RecorderView>(Recorder.new);

/// Keeps the last minutes of the road: the camera writes films of one minute, and only the newest three stay. A tap puts them
/// into a folder of their own, with the speed and the place of each second beside them. Nothing leaves the device.
class Recorder extends Notifier<RecorderView> {
  static const seconds = 60, ring = 3;
  Timer? _next;
  int _from = 0;
  bool _busy = false, _keepNext = false;
  final List<(int, double, double, double)> _track = [];

  static Directory get folder => Folder.folder('road');
  static List<File> films() => [
    for (final f in folder.listSync())
      if (f is File && f.path.endsWith('.mp4')) f,
  ]..sort((a, b) => b.path.compareTo(a.path));

  @override
  RecorderView build() {
    ref.onDispose(() {
      _next?.cancel();
      state.camera?.dispose();
    });
    ref.listen(meProvider.select((m) => m.here), (_, h) {
      if (h == null || !state.on) return;
      _track.add((h.when.round(), h.at.$2, h.at.$1, h.speed));
      _track.removeWhere((x) => x.$1 < h.when - seconds * (ring + 2));
    });
    return RecorderView(kept: films().length);
  }

  Future<bool> start() async {
    if (state.on) return true;
    try {
      final all = await availableCameras();
      final back = all.where((c) => c.lensDirection == CameraLensDirection.back).firstOrNull ?? all.first;
      final c = CameraController(back, ResolutionPreset.high, enableAudio: false);
      await c.initialize();
      await c.startVideoRecording();
      _from = Clock.unix;
      state = RecorderView(camera: c, on: true, kept: films().length);
      ref.read(meProvider.notifier).need(this, Need.guide);
      _next = Timer.periodic(const Duration(seconds: seconds), (_) => _turn());
      return true;
    } on Object catch (e) {
      Log.warn('recorder', e);
      state = RecorderView(failed: true, kept: films().length);
      return false;
    }
  }

  /// Ends one film and begins the next at once.
  Future<void> _turn({bool last = false}) async {
    final c = state.camera;
    if (c == null || _busy) return;
    _busy = true;
    try {
      final f = File((await c.stopVideoRecording()).path), from = _from;
      _from = Clock.unix;
      if (!last) await c.startVideoRecording();
      final all = [...state.clips, Clip(f, from)];
      while (all.length > ring) {
        await _drop(all.removeAt(0));
      }
      state = state.copy(clips: all);
      if (_keepNext) {
        _keepNext = false;
        await _put();
      }
    } on Object catch (e) {
      Log.warn('recorder', e);
    }
    _busy = false;
  }

  static Future<void> _drop(Clip c) async {
    if (c.file.existsSync()) await c.file.delete().then((_) {}, onError: (_) {});
  }

  /// Keeps the last minutes, up to this moment.
  Future<void> keep() async {
    _keepNext = true;
    await _turn();
  }

  Future<void> _put() async {
    for (final c in state.clips) {
      final t = DateTime.fromMillisecondsSinceEpoch(c.from * 1000);
      String two(int n) => '$n'.padLeft(2, '0');
      final name = '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}-${two(t.minute)}-${two(t.second)}';
      final to = '${folder.path}/$name';
      await c.file.copy('$to.mp4');
      await _drop(c);
      await Folder.write(
        File('$to.json'),
        utf8.encode(
          jsonEncode([
            for (final x in _track)
              if (x.$1 >= c.from && x.$1 <= c.from + seconds + 5)
                {'when': x.$1, 'lat': x.$2, 'lon': x.$3, if (x.$4 >= 0) 'speed': (x.$4 * 36).round() / 10},
          ]),
        ),
      );
    }
    state = state.copy(clips: const [], kept: films().length);
  }

  Future<void> stop() async {
    _next?.cancel();
    final c = state.camera;
    if (c == null) return;
    // A film that is just changed ends first.
    for (var i = 0; _busy && i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await _turn(last: true);
    for (final x in state.clips) {
      await _drop(x);
    }
    ref.read(meProvider.notifier).done(this);
    state = RecorderView(kept: films().length);
    await c.dispose();
    _track.clear();
  }

  Future<void> remove(File f) async {
    await f.delete();
    final j = File(f.path.replaceFirst(RegExp(r'\.mp4$'), '.json'));
    if (j.existsSync()) await j.delete();
    state = state.copy(kept: films().length);
  }
}
