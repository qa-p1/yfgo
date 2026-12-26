import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';

import 'folder.dart';
import 'give_back.dart';
import 'log.dart';

/// 16 bit, one channel, as a file that every player knows.
Uint8List wav(Int16List s, int rate) {
  final b = ByteData(44 + s.length * 2);
  void text(int at, String t) {
    for (var i = 0; i < t.length; i++) {
      b.setUint8(at + i, t.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  b.setUint32(4, 36 + s.length * 2, Endian.little);
  text(8, 'WAVEfmt ');
  b
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  text(36, 'data');
  b.setUint32(40, s.length * 2, Endian.little);
  for (var i = 0; i < s.length; i++) {
    b.setInt16(44 + i * 2, s[i], Endian.little);
  }
  return b.buffer.asUint8List();
}

/// Soft tones one after the other, each with a rise and a fall so nothing clicks.
Uint8List tones(List<(double hertz, int ms)> l, {int rate = 22050}) {
  final out = <int>[];
  for (final (hz, ms) in l) {
    final n = rate * ms ~/ 1000;
    for (var i = 0; i < n; i++) {
      final t = i / rate, up = math.min(1.0, i / (rate * 0.008)), down = math.pow(1 - i / n, 1.6);
      final v = hz == 0 ? 0.0 : math.sin(2 * math.pi * hz * t) * 0.75 + math.sin(4 * math.pi * hz * t) * 0.15;
      out.add((v * up * down * 24000).round());
    }
  }
  return wav(Int16List.fromList(out), rate);
}

/// A sound that goes on until [stop]: the whistle, a phone that rings, an alarm. It is heard with the ringer off too.
class Loop {
  AudioPlayer? _player;

  /// Tests look here and hear nothing.
  static List<String>? kept;

  Future<void> play(String name, Uint8List sound) async {
    if (kept != null) return kept!.add(name);
    try {
      final f = File('${Folder.folder('voice').path}/$name.wav');
      await f.writeAsBytes(sound, flush: true);
      final p = _player ??= AudioPlayer();
      if (Platform.isAndroid || Platform.isIOS) {
        await p.setAudioContext(
          AudioContext(
            android: const AudioContextAndroid(
              usageType: AndroidUsageType.alarm,
              contentType: AndroidContentType.sonification,
              audioFocus: AndroidAudioFocus.gainTransient,
            ),
            iOS: AudioContextIOS(category: AVAudioSessionCategory.playback),
          ),
        );
      }
      await p.setReleaseMode(ReleaseMode.loop);
      await p.play(DeviceFileSource(f.path), volume: 1);
    } on Object catch (e) {
      Log.warn('sound', e);
    }
  }

  Future<void> stop() async {
    final p = _player;
    _player = null;
    try {
      await p?.stop();
      await p?.dispose();
      if (p != null) unawaited(giveSoundBack(() => _player != null));
    } on Object catch (e) {
      Log.warn('sound', e);
    }
  }
}

/// A whistle that carries far: two tones close together in the range that ears hear best, three times, then a rest.
Uint8List whistle({int rate = 22050}) {
  final out = Int16List(rate * 3);
  for (final from in [0.0, 0.7, 1.4]) {
    for (var i = 0; i < rate * 0.5; i++) {
      final t = i / rate,
          edge = math.min(1.0, math.min(t, 0.5 - t) * 80),
          beat = 1 + 0.25 * math.sin(2 * math.pi * 38 * t);
      final v = math.sin(2 * math.pi * 2950 * t) + math.sin(2 * math.pi * 3150 * t);
      out[(from * rate).round() + i] = (v / 2.5 * beat * edge * 32000).round().clamp(-32767, 32767);
    }
  }
  return wav(out, rate);
}

/// A calm ring like that of a phone.
Uint8List ringing() => tones(const [
  (659, 160), (784, 160), (988, 160), (784, 160), (659, 160), (784, 160), (988, 420), (0, 1500), //
]);
