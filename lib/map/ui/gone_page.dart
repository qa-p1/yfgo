import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:yf_kit/yf_kit.dart';

import '../../core/sheet/map_page.dart';
import '../../core/words/words.dart';
import 'place_row.dart';

/// Instead of a page that was not told what to show: after the system closed the app, or from an old link.
class GonePage extends StatelessWidget {
  const GonePage({super.key});

  @override
  Widget build(BuildContext context) => MapPage(
    head: PageTop(w('Not here any more')),
    children: [
      CalmCard(
        w('This page has lost what it was about.'),
        icon: Ph.info,
        detail: w('Open it again from the map.'),
        action: w('To the map'),
        onAction: () => context.go('/'),
      ),
    ],
  );
}
