import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import 'point_page.dart';
import 'sun_page.dart';

/// The pages, tools and settings of this folder.
final toolsPart = PartOfApp(
  routes: [yfRoute('/sun', (context, s) => const SunPage()), yfRoute('/point', (context, s) => const PointPage())],
  entries: const [
    Entry(
      'Sun and shade',
      Ph.sun,
      '/sun',
      words: 'shadow sunrise sunset golden hour moon light photo time day',
      order: 30,
      features: ['map-3', 'sky-4'],
    ),
    Entry(
      'What is that over there?',
      Ph.binoculars,
      '/point',
      words: 'point compass name hill mountain tower building look',
      order: 31,
      features: ['find-16'],
    ),
  ],
);
