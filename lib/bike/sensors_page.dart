import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import 'record.dart';
import 'sensors.dart';

/// Joins a strap, a pedal or a crank.
class SensorsPage extends ConsumerStatefulWidget {
  const SensorsPage({super.key});
  @override
  ConsumerState<SensorsPage> createState() => _SensorsPageState();
}

class _SensorsPageState extends ConsumerState<SensorsPage> {
  late final Sensors _sensors = ref.read(sensorsProvider.notifier);
  late final Record _record = ref.read(recordProvider.notifier);
  bool _rides = false;

  @override
  void initState() {
    super.initState();
    _record;
    Future.microtask(_sensors.join);
  }

  @override
  void dispose() {
    // During a ride they stay joined.
    if (!_rides) Future.microtask(_sensors.leave);
    super.dispose();
  }

  static String _kinds(Set<SensorKind> k) => [
    if (k.contains(SensorKind.heart)) w('Heart rate'),
    if (k.contains(SensorKind.power)) w('Power'),
    if (k.contains(SensorKind.cadence)) w('Turns of the pedals'),
  ].join(', ');

  @override
  Widget build(BuildContext context) {
    _rides = ref.watch(recordProvider.select((v) => v.now != Recording.off));
    final v = ref.watch(sensorsProvider), p = context.yf;
    return MapPage(
      head: PageTop(w('Heart rate and power')),
      bottom: YfPrimaryButton(
        label: v.looking ? w('Looking') : w('Look for sensors'),
        icon: Ph.bluetooth,
        busy: v.looking,
        onTap: _sensors.look,
      ),
      children: [
        if (v.off)
          YfCard(
            child: YfRow(
              icon: Ph.bluetoothSlash,
              title: w('Bluetooth is not there'),
              detail: w('It is off, yfgo may not use it, or this device has none.'),
            ),
          ),
        if (v.heart != null || v.power != null || v.cadence != null)
          YfCard(
            child: Text(
              [
                if (v.heart case final x?) w('{n} beats a minute', {'n': x}),
                if (v.power case final x?) '$x W',
                if (v.cadence case final x?) w('{n} turns a minute', {'n': x}),
              ].join(', '),
              style: YfType.heading.copyWith(color: p.ink),
            ),
          ),
        if (v.mine.isNotEmpty) ...[
          YfSection(w('Yours')),
          YfCard.rows([
            for (final s in v.mine)
              YfRow(
                icon: Ph.heartbeat,
                title: s.name.isEmpty ? w('Sensor') : s.name,
                detail: s.joined
                    ? w('Joined. {what}', {'what': _kinds(s.kinds)})
                    : w('Not near, or asleep. It joins by itself.'),
                trailing: YfIconButton(
                  icon: Ph.x,
                  label: w('Forget {name}', {'name': s.name}),
                  onTap: () => _sensors.remove(s),
                ),
              ),
          ]),
        ],
        if (v.found.isNotEmpty) ...[
          YfSection(w('Found')),
          YfCard.rows([
            for (final s in v.found)
              YfRow(
                icon: Ph.plus,
                title: s.name.isEmpty ? w('Sensor without a name') : s.name,
                detail: _kinds(s.kinds),
                onTap: () => _sensors.add(s),
              ),
          ]),
        ],
        Text(
          w(
            'Put the strap on or turn the pedals once, then they wake up. What they tell is written into the recording.',
          ),
          style: YfType.body.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
