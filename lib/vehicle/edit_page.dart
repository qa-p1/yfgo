import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Table;
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/clock.dart';
import '../core/db/db.dart' show Table, dbProvider;
import '../core/garage.dart';
import '../core/leave.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/tell.dart';
import '../core/ui/number_row.dart';
import '../core/words/words.dart';
import '../world/chargers.dart';
import 'garage_page.dart';

/// Makes a vehicle or changes one. What is left empty is not known, and nothing is made up for it.
class EditPage extends ConsumerStatefulWidget {
  const EditPage({super.key, this.id});
  final String? id;
  @override
  ConsumerState<EditPage> createState() => _EditPageState();
}

class _EditPageState extends ConsumerState<EditPage> with Once {
  late MyVehicle _v = ref.read(garageProvider).where((v) => v.id == widget.id).firstOrNull ?? const MyVehicle();
  late final _name = TextEditingController(text: _v.name);
  bool get _new => widget.id == null;

  @override
  void initState() {
    super.initState();
    // Made now and not when they are first drawn: a page that closes before could not make them any more.
    [_name];
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _set(MyVehicle v) => setState(() => _v = v);

  Future<void> _save() => once(() async {
    final v = _v.copy(name: _name.text.trim()), settings = ref.read(settingsProvider.notifier);
    final id = await ref.read(dbProvider).put(Table.vehicles, v.toJson(), id: _new ? null : widget.id);
    settings.put(v.moto ? motoSetting : carSetting, id);
    final notice = TellId.of('service$id');
    await Tell.cancel(notice);
    // A week before, at ten in the morning: time enough to call the garage.
    final early = v.service - 7 * 86400;
    if (v.service > Clock.unix) {
      await Tell.ask();
      await Tell.at(
        notice,
        early > Clock.unix ? early : Clock.unix + 60,
        w('Service for {name}', {'name': v.title}),
        w('It is due soon.'),
        route: '/garage',
      );
    }
    if (mounted) leave(context);
  });

  Future<void> _remove() => once(() async {
    final db = ref.read(dbProvider), id = widget.id!;
    await db.remove(Table.vehicles, id);
    await Tell.cancel(TellId.of('service$id'));
    if (!mounted) return;
    showYfToast(context, w('{name} is gone.', {'name': _v.title}), action: w('Undo'), onAction: db.undo);
    leave(context);
  });

  Future<void> _service() async {
    final now = Clock.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _v.service > 0
          ? DateTime.fromMillisecondsSinceEpoch(_v.service * 1000)
          : now.add(const Duration(days: 180)),
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 10),
    );
    if (d != null) _set(_v.copy(service: DateTime(d.year, d.month, d.day, 10).millisecondsSinceEpoch ~/ 1000));
  }

  @override
  Widget build(BuildContext context) {
    final v = _v, m = ref.watch(amountsProvider);
    final unit = fuelUnit(v.fuel);
    return MapPage(
      rest: SheetRest.full,
      head: PageTop(
        _new ? w('Add a vehicle') : v.title,
        actions: [
          if (!_new) YfIconButton(icon: Ph.trash, label: w('Delete {name}', {'name': v.title}), onTap: _remove),
        ],
      ),
      bottom: YfPrimaryButton(label: w('Keep it'), icon: Ph.check, onTap: _save),
      children: [
        YfField(controller: _name, hint: kindName(v.kind), icon: Ph.pencilSimple, onPage: true),
        YfChips<YfVehicleKind>(
          value: v.kind,
          choices: [for (final k in YfVehicleKind.values) YfChoice(k, kindName(k), icon: vehicleIcon(k))],
          onChanged: (k) => _set(v.copy(kind: k)),
        ),
        YfChips<YfFuel>(
          value: v.fuel,
          choices: [for (final f in YfFuel.values) YfChoice(f, fuelName(f))],
          onChanged: (f) => _set(v.copy(fuel: f)),
        ),
        YfCard(
          child: Column(
            children: [
              NumberRow(
                label: w('Takes for 100 km'),
                value: v.per100,
                unit: unit,
                hint: writeNumber(double.parse(MyVehicle.usualUse(v.kind, v.fuel).toStringAsFixed(1))),
                onChanged: (x) => _set(v.copy(per100: x)),
              ),
              NumberRow(
                label: v.electric ? w('Battery') : w('Tank'),
                value: v.holds,
                unit: unit,
                onChanged: (x) => _set(v.copy(holds: x)),
              ),
              if (v.electric)
                NumberRow(
                  label: w('Fastest charging'),
                  value: v.mostKw,
                  unit: 'kW',
                  onChanged: (x) => _set(v.copy(mostKw: x)),
                ),
            ],
          ),
        ),
        if (v.electric)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in plugNames.entries)
                YfPress(
                  radius: YfRadii.chip,
                  selected: v.plugs.contains(e.key),
                  color: v.plugs.contains(e.key) ? context.yf.accent : context.yf.surface,
                  onTap: () => _set(
                    v.copy(
                      plugs: v.plugs.contains(e.key)
                          ? [
                              for (final x in v.plugs)
                                if (x != e.key) x,
                            ]
                          : [...v.plugs, e.key],
                    ),
                  ),
                  child: SizedBox(
                    height: YfSize.minTap,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Center(
                        widthFactor: 1,
                        child: Text(
                          e.value,
                          style: YfType.strong.copyWith(
                            color: v.plugs.contains(e.key) ? context.yf.onAccent : context.yf.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        YfSection(w('Size, with everything on it')),
        YfCard(
          child: Column(
            children: [
              NumberRow(
                label: w('Height'),
                value: v.height,
                unit: 'm',
                onChanged: (x) => _set(v.copy(height: x)),
              ),
              NumberRow(
                label: w('Width'),
                value: v.width,
                unit: 'm',
                onChanged: (x) => _set(v.copy(width: x)),
              ),
              NumberRow(
                label: w('Length'),
                value: v.length,
                unit: 'm',
                onChanged: (x) => _set(v.copy(length: x)),
              ),
              NumberRow(
                label: w('Weight'),
                value: v.weight,
                unit: 't',
                onChanged: (x) => _set(v.copy(weight: x)),
              ),
              NumberRow(
                label: w('Top speed'),
                value: v.top,
                unit: 'km/h',
                onChanged: (x) => _set(v.copy(top: x)),
              ),
            ],
          ),
        ),
        YfSection(w('Service')),
        YfCard.rows([
          YfRow(
            icon: Ph.wrench,
            title: v.service == 0 ? w('Choose the day') : m.day(v.service),
            detail: w('I tell you a week before'),
            trailing: v.service == 0
                ? null
                : YfIconButton(icon: Ph.x, label: w('No service'), onTap: () => _set(v.copy(service: 0))),
            onTap: _service,
          ),
          NumberRow(
            label: w('Or at'),
            value: v.serviceKm.toDouble(),
            unit: 'km',
            onChanged: (x) => _set(v.copy(serviceKm: x.round())),
          ),
        ]),
      ],
    );
  }
}
