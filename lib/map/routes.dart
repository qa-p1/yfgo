import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import 'compare_page.dart';
import 'layers/air.dart';
import 'layers/all.dart';
import 'layers/layer.dart';
import 'layers/old_maps.dart';
import 'layers_page.dart';
import 'sources_page.dart';
import 'time_page.dart';

/// The pages, tools and settings of this folder.
final mapPart = PartOfApp(
  start: (ref) {
    MapLayers.add([...mapLayers, airLayer, oldMaps]);
    ref.listenManual(layersProvider, (_, _) {});
  },
  routes: [
    yfRoute('/layers', (context, s) => const LayersPage()),
    yfRoute('/map/compare', (context, s) => const ComparePage()),
    yfRoute('/sources', (context, s) => const SourcesPage()),
    yfRoute('/map/time', (context, s) => const TimePage()),
  ],
  entries: const [
    Entry(
      'Who made this map',
      Ph.info,
      '/sources',
      words: 'sources credit licence openstreetmap copyright thanks',
      kind: EntryKind.setting,
      order: 900,
    ),
    Entry(
      'How the map looks',
      Ph.stack,
      '/layers',
      words: 'layers look night satellite theme colours names language words size cycle rain snow railway sea contour buildings 3d',
      kind: EntryKind.setting,
      order: 10,
      features: [
        'map-1', 'map-2', 'map-4', 'map-5', 'map-7', 'map-8', 'map-9', 'map-10', 'map-11', 'map-14', 'map-15', //
        'safe-7', 'smart-13',
      ],
    ),
    Entry(
      'Two maps side by side',
      Ph.columns,
      '/map/compare',
      words: 'compare split satellite',
      order: 50,
      features: ['map-12'],
    ),
    Entry(
      'Old maps by year',
      Ph.clockCounterClockwise,
      '/map/time',
      words: 'history time machine past borders',
      order: 51,
      features: ['map-13'],
    ),
  ],
);
