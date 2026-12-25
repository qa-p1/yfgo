import 'dart:io';

import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/speak.dart';
import '../core/spot.dart';
import '../core/ui/pick_first.dart';
import '../core/words/words.dart';
import '../world/ways.dart';
import '../map/chrome.dart';
import 'camera_page.dart';
import 'car_gone.dart';
import 'car_link.dart';
import 'car_page.dart';
import 'drive_page.dart';
import 'guide_service.dart';
import 'parked_page.dart';
import 'parking_page.dart';
import 'rain_page.dart';
import 'recorder_page.dart';
import 'speed_now.dart';
import 'traffic_layer.dart';
import 'voice.dart';
import 'voice_page.dart';
import 'voices.dart';

/// The pages, tools and settings of this folder.
final guidePart = PartOfApp(
  start: (ref) {
    CarGone.take(ref);
    watchTraffic(ref);
    ref.listenManual(carProvider, (_, _) {});
    ref.listenManual(naturalLoadProvider, (_, _) {});
    Speak.chosen = ref.read(voiceProvider).words;
    MapChrome.speed = const SpeedNow();
    Speak.tick = ref.read(voiceProvider).tick;
    Speak.ring = ref.read(voiceProvider).ring;
    Speak.room = () => ref.read(guideProvider.notifier).room;
  },
  routes: [
    yfRoute('/guide', (context, state) {
      final x = state.extra;
      return DrivePage(going: x is Going ? x : null);
    }),
    yfRoute('/guide/voice', (context, state) => const VoicePage()),
    yfRoute('/car', (context, state) => const CarPage()),
    yfRoute('/parked', (context, state) => const ParkedPage()),
    yfRoute('/parking', (context, state) {
      final x = state.extra;
      return x is Spot
          ? ParkingPage(to: x)
          : PickFirst(
              title: w('Parking near which place?'),
              then: (s) => ParkingPage(to: s),
            );
    }),
    yfRoute('/rain', (context, state) {
      final x = state.extra;
      return switch (x) {
        final Way way => RainPage(way: way),
        (final Way way, final int start) => RainPage(way: way, start: start),
        _ => const RainAsk(),
      };
    }),
    if (Platform.isAndroid || Platform.isIOS) ...[
      yfRoute('/recorder', (context, state) => const RecorderPage()),
      yfRoute('/guide/camera', (context, state) => const CameraPage()),
    ],
  ],
  entries: [
    const Entry(
      'Voice',
      Ph.speakerHigh,
      '/guide/voice',
      words: 'talk speak silent sounds natural voice language camera warnings music',
      kind: EntryKind.setting,
      features: ['drive-1', 'drive-4', 'drive-6', 'drive-7'],
      order: 50,
    ),
    const Entry(
      'Car screen',
      Ph.carProfile,
      '/car',
      words: 'car holder dark large buttons mirror head up windscreen',
      features: ['drive-8'],
      order: 47,
    ),
    const Entry(
      'Where I parked',
      Ph.letterCircleP,
      '/parked',
      words: 'parked car find floor meter ticket bluetooth',
      features: ['drive-10'],
      order: 25,
    ),
    const Entry(
      'Parking near a place',
      Ph.letterCircleP,
      '/parking',
      words: 'car park parking garage price free',
      features: ['drive-11'],
      order: 26,
    ),
    const Entry(
      'Rain on the way',
      Ph.cloudRain,
      '/rain',
      words: 'rain weather route forecast dry',
      features: ['drive-16'],
      order: 35,
    ),
    if (Platform.isAndroid || Platform.isIOS) ...[
      const Entry(
        'Look through the camera',
        Ph.camera,
        '/guide/camera',
        words: 'arrows street augmented reality metro exit',
        features: ['walk-10'],
        order: 61,
      ),
      const Entry(
        'Dash recorder',
        Ph.record,
        '/recorder',
        words: 'dash cam camera film road record accident',
        features: ['drive-17'],
        order: 60,
      ),
    ],
  ],
);
