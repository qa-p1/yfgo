import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';

/// "Kilometres, 24 hours, °C": the units in one line.
String unitsNow(WidgetRef ref) {
  final m = ref.watch(amountsProvider);
  return [
    m.miles ? w('Miles') : w('Kilometres'),
    m.halfDay ? w('12 hours') : w('24 hours'),
    m.fahrenheit ? '°F' : '°C',
  ].join(', ');
}

/// Miles or kilometres, the hours, the heat and the numbers. Until something is changed they follow the device.
class UnitsOfPage extends ConsumerWidget {
  const UnitsOfPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(amountsProvider), s = ref.read(settingsProvider.notifier);
    final own = ref.watch(setting(amountsSetting)).isNotEmpty;
    void put(Amounts x) => s.put(amountsSetting, x.toJson());
    Widget pair(String title, String a, String b, bool second, void Function(bool) then) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(title, style: YfType.strong.copyWith(color: context.yf.ink)),
        YfSegmented<bool>(values: const [false, true], labels: [a, b], value: second, onChanged: then),
      ],
    );
    return MapPage(
      head: PageTop(w('Units')),
      children: [
        YfCard.rows(gap: 18, [
          pair(w('Ways'), w('Kilometres'), w('Miles'), m.miles, (v) => put(m.copy(miles: v))),
          if (m.miles) pair(w('Short ways'), w('Feet'), w('Yards'), m.yards, (v) => put(m.copy(yards: v))),
          pair(w('Hours'), '17:30', '5:30 ${w('pm')}', m.halfDay, (v) => put(m.copy(halfDay: v))),
          pair(w('Heat'), '°C', '°F', m.fahrenheit, (v) => put(m.copy(fahrenheit: v))),
          pair(w('Numbers'), '1,234.5', '1.234,5', m.comma, (v) => put(m.copy(comma: v))),
        ]),
        Text(
          w('So it looks: {way}, {short}, {hour}, {heat}', {
            'way': m.way(12400),
            'short': m.way(350),
            'hour': m.hour(Clock.unix),
            'heat': m.heat(21),
          }),
          style: YfType.body.copyWith(color: context.yf.inkSoft),
        ),
        if (own) YfQuietButton(label: w('As my device has it'), onTap: () => s.forget(amountsSetting)),
      ],
    );
  }
}
