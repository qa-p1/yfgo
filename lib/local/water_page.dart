import 'package:flutter/widgets.dart';

import '../core/words/words.dart';
import '../world/near_page.dart';

/// Free water, toilets and a place to sit.
class WaterPage extends StatelessWidget {
  const WaterPage({super.key});

  @override
  Widget build(BuildContext context) => NearPage(
    title: w('Water, toilets, a seat'),
    none: w('None is known around here. Metro stations, malls and places of worship usually have it.'),
    sorts: const [
      NearSort('Water to drink', ['water']),
      NearSort('Toilets', ['toilets']),
      NearSort('Step free toilets', ['toilets'], flags: ['wheelchair'], within: 8000),
      NearSort('A seat', ['bench', 'park', 'garden'], within: 1500),
      NearSort('Free Wi-Fi', ['wifi', 'cafe', 'library'], flags: ['wifi']),
    ],
  );
}
