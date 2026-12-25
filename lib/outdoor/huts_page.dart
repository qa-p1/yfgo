import 'package:flutter/widgets.dart';

import '../core/words/words.dart';
import '../world/near_page.dart';

/// Springs, shelters, camp sites, toilets.
class HutsPage extends StatelessWidget {
  const HutsPage({super.key});

  @override
  Widget build(BuildContext context) => NearPage(
    title: w('Water, huts and camps'),
    none: w('None is known around here.'),
    sorts: const [
      NearSort('Water', ['water', 'spring'], within: 15000),
      NearSort('Huts and shelters', ['hut'], within: 40000),
      NearSort('Camp sites', ['camp_site'], within: 40000),
      NearSort('Viewpoints', ['viewpoint', 'peak'], within: 25000),
      NearSort('Toilets', ['toilets'], within: 10000),
      NearSort('Waterfalls and caves', ['waterfall', 'cave'], within: 60000),
    ],
  );
}
