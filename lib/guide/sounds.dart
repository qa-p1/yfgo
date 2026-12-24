import 'dart:math' as math;
import 'dart:typed_data';

import '../core/bridge/api/guide.dart';
import '../core/bridge/api/route.dart';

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

/// What is heard in place of words: down for left, up for right, three for the target, one deep knock for a warning.
List<(double, int)> soundOf(YfSay s, [YfAct? act]) => switch (s.kind) {
  YfSayKind.alert => const [(392, 140), (0, 40), (392, 220)],
  YfSayKind.offWay => const [(330, 160), (262, 260)],
  YfSayKind.arrive || YfSayKind.stop => const [(523, 130), (659, 130), (784, 320)],
  YfSayKind.start => const [(523, 220)],
  _ => switch (s.knock) {
    YfKnock.left => const [(784, 130), (0, 25), (523, 240)],
    YfKnock.right => const [(523, 130), (0, 25), (784, 240)],
    _ => const [(659, 220)],
  },
};
