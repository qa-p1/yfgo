import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/garage.dart';
import '../core/leave.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/ui/number_row.dart';
import '../core/words/money.dart';
import '../core/words/words.dart';
import 'book.dart';
import 'garage_page.dart';

/// "I just filled up": three numbers, and one tap keeps them.
class FillPage extends ConsumerStatefulWidget {
  const FillPage({super.key, required this.id});
  final String id;
  @override
  ConsumerState<FillPage> createState() => _FillPageState();
}

class _FillPageState extends ConsumerState<FillPage> {
  double _km = 0, _units = 0, _money = 0;
  bool _full = true, _busy = false;

  Future<void> _keep(MyVehicle v, List<Fill> before) async {
    setState(() => _busy = true);
    await addFill(ref, v, Fill(when: Clock.unix, km: _km, units: _units, money: _money, full: _full), before);
    if (mounted) leave(context);
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(garageProvider).where((v) => v.id == widget.id).firstOrNull;
    final fills = ref.watch(fillsProvider(widget.id)), m = ref.watch(amountsProvider);
    if (v == null) return MapPage(head: PageTop(w('Your vehicles')), children: const []);
    final last = fills.where((f) => f.km > 0).lastOrNull?.km ?? 0;
    final less = _km > 0 && _km <= last;
    final p = context.yf, unit = fuelUnit(v.fuel);
    return MapPage(
      head: PageTop(v.electric ? w('I just charged') : w('I just filled up')),
      bottom: YfPrimaryButton(
        label: w('Keep it'),
        icon: Ph.check,
        busy: _busy,
        onTap: _units > 0 && !less ? () => _keep(v, fills) : null,
      ),
      children: [
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NumberRow(
                label: v.electric ? w('Charged') : w('Filled'),
                value: _units,
                unit: unit,
                onChanged: (x) => setState(() => _units = x),
              ),
              NumberRow(
                label: w('Paid'),
                value: _money,
                unit: ref.watch(moneyProvider).sign,
                onChanged: (x) => setState(() => _money = x),
              ),
              NumberRow(
                label: w('On the clock'),
                value: _km,
                unit: 'km',
                hint: last > 0 ? writeNumber(last) : null,
                onChanged: (x) => setState(() => _km = x),
              ),
              if (less)
                Text(
                  w('That is less than last time, {n} km.', {'n': m.number(last)}),
                  style: YfType.caption.copyWith(color: p.warn),
                ),
            ],
          ),
        ),
        YfCard(
          child: YfSwitchRow(
            icon: v.electric ? Ph.batteryFull : Ph.gasPump,
            title: v.electric ? w('It is full now') : w('The tank is full now'),
            detail: w('The use is counted from full to full'),
            value: _full,
            onChanged: (x) => setState(() => _full = x),
          ),
        ),
        if (_units > 0 && _money > 0)
          Text(
            w('That is {price} for one {unit}. Your ways are counted with it from now on.', {
              'price': ref.watch(moneyProvider).say(_money / _units, m),
              'unit': unit,
            }),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
      ],
    );
  }
}
