import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/clock.dart';
import '../core/countries.dart';
import '../core/location.dart';
import '../core/rates.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';

/// Units of one sort: each with how much of the first one it is. Heat is counted by [convert] itself.
const unitSorts = <String, Map<String, double>>{
  'Length': {
    'm': 1,
    'km': 1000,
    'cm': 0.01,
    'mm': 0.001,
    'mi': 1609.344,
    'yd': 0.9144,
    'ft': 0.3048,
    'in': 0.0254,
    'nmi': 1852,
  },
  'Area': {
    'm²': 1,
    'km²': 1e6,
    'ha': 1e4,
    'acre': 4046.8564224,
    'ft²': 0.09290304,
    'sq mi': 2589988.110336,
    'bigha': 2529.29,
  },
  'Weight': {
    'kg': 1,
    'g': 0.001,
    't': 1000,
    'lb': 0.45359237,
    'oz': 0.028349523125,
    'st': 6.35029318,
    'tola': 0.0116638038,
  },
  'Heat': {'°C': 1, '°F': 1, 'K': 1},
  'Speed': {'km/h': 1, 'm/s': 3.6, 'mph': 1.609344, 'kn': 1.852},
  'Volume': {'l': 1, 'ml': 0.001, 'm³': 1000, 'gal US': 3.785411784, 'gal UK': 4.54609, 'fl oz': 0.0295735295625},
};

double convert(String sort, double v, String from, String to) {
  if (sort == 'Heat') {
    final c = switch (from) {
      '°F' => (v - 32) / 1.8,
      'K' => v - 273.15,
      _ => v,
    };
    return switch (to) {
      '°F' => c * 1.8 + 32,
      'K' => c + 273.15,
      _ => c,
    };
  }
  final u = unitSorts[sort]!;
  return v * u[from]! / u[to]!;
}

/// Turns prices, miles, feet and degrees into yours.
class ConvertPage extends ConsumerStatefulWidget {
  const ConvertPage({super.key});
  @override
  ConsumerState<ConvertPage> createState() => _ConvertPageState();
}

class _ConvertPageState extends ConsumerState<ConvertPage> {
  final _value = TextEditingController(text: '1');
  String _sort = 'Money';
  String? _from;

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  /// The money of the country around you, else the euro.
  String _own(Map<String, Country> all) {
    final at = ref.read(meProvider).at;
    final c = at == null ? '' : yfZone(lon: at.$1, lat: at.$2, when: Clock.unix).country;
    return all[c]?.money.firstOrNull ?? 'EUR';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), money = _sort == 'Money';
    final rates = ref.watch(ratesProvider).value ?? Rates.none;
    final own = _own(ref.watch(countriesProvider).value ?? const {});
    const first = ['INR', 'USD', 'EUR', 'GBP', 'JPY', 'CNY', 'AED', 'AUD', 'CAD', 'SGD', 'CHF', 'THB'];
    final units = money
        ? {
            if (rates.euro.containsKey(own)) own,
            for (final m in first)
              if (rates.euro.containsKey(m)) m,
            ...rates.euro.keys,
          }.toList()
        : unitSorts[_sort]!.keys.toList();
    final from = units.contains(_from) ? _from! : units.first;
    final v = double.tryParse(_value.text.trim().replaceAll(',', '.'));
    String said(double x) {
      final n = x.abs();
      return a.number(
        x,
        n == 0 || n >= 1000
            ? 0
            : n >= 10
            ? 1
            : n >= 0.1
            ? 2
            : 5,
      );
    }

    return MapPage(
      head: PageTop(w('Money and units')),
      children: [
        YfChips<String>(
          scroll: true,
          value: _sort,
          choices: [YfChoice('Money', w('Money')), for (final s in unitSorts.keys) YfChoice(s, w(s))],
          onChanged: (x) => setState(() {
            _sort = x;
            _from = null;
          }),
        ),
        YfField(
          controller: _value,
          hint: w('How much?'),
          icon: Ph.calculator,
          onPage: true,
          keyboard: const TextInputType.numberWithOptions(decimal: true, signed: true),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => FocusScope.of(context).unfocus(),
        ),
        YfChips<String>(
          scroll: true,
          value: from,
          choices: [for (final u in units.take(money ? 14 : 12)) YfChoice(u, u)],
          onChanged: (x) => setState(() => _from = x),
        ),
        if (v == null)
          Text(w('Write a number.'), style: YfType.body.copyWith(color: p.inkSoft))
        else
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                for (final u in units)
                  if (u != from)
                    if (money ? rates.of(from, u) : convert(_sort, 1, from, u) case final double k)
                      Row(
                        children: [
                          Expanded(
                            child: Text(u, style: YfType.body.copyWith(color: p.inkSoft)),
                          ),
                          Text(
                            said(money ? v * k : convert(_sort, v, from, u)),
                            style: YfType.numberSmall.copyWith(color: p.ink, fontSize: 17),
                          ),
                        ],
                      ),
              ],
            ),
          ),
        if (money)
          Text(
            rates.day.isEmpty
                ? w('The rates come with the next connection.')
                : w('Rates of {day}, European Central Bank.', {'day': rates.day}),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
      ],
    );
  }
}
