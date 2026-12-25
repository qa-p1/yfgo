import '../core/bridge/api/guide.dart';
import '../core/bridge/api/route.dart';

export '../core/tones.dart' show tones, wav;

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
