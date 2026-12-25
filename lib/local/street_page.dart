import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/words/words.dart';
import '../world/near_page.dart';

/// Which sort comes first at an hour: tea in the morning, markets by day, food in the evening.
int streetFirst(int hour) => hour < 11
    ? 1
    : hour < 17
    ? 2
    : 0;

/// Markets and stalls by the hour.
class StreetPage extends ConsumerWidget {
  const StreetPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hour = moment(Clock.unix).hour;
    return NearPage(
      title: w('Street food and markets'),
      first: streetFirst(hour),
      said: Text(
        hour < 11
            ? w('Morning: tea and breakfast are out.')
            : hour < 17
            ? w('By day the markets are full. Stalls with food come out from about five.')
            : hour < 23
            ? w('Now the stalls are alive.')
            : w('Late: only a few are still open.'),
        style: YfType.strong.copyWith(color: context.yf.inkSoft),
      ),
      sorts: const [
        NearSort('Quick food', ['fast_food', 'ice_cream', 'sweets'], within: 2500),
        NearSort('Tea and breakfast', ['tea', 'bakery', 'cafe', 'sweets'], within: 2500),
        NearSort('Markets', ['market'], within: 12000),
      ],
    );
  }
}
