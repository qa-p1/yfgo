import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/clock.dart';
import '../core/folder.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../directions/directions.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import 'car_gone.dart';
import '../core/parked.dart';

/// Where the car stands: the way back, the floor, a photo and the meter.
class ParkedPage extends ConsumerStatefulWidget {
  const ParkedPage({super.key});
  @override
  ConsumerState<ParkedPage> createState() => _ParkedPageState();
}

class _ParkedPageState extends ConsumerState<ParkedPage> with OnMap {
  final _floor = TextEditingController(), _note = TextEditingController();

  @override
  void initState() {
    super.initState();
    CarGone.take(ref);
    _read();
  }

  void _read() {
    final c = ref.read(parkedProvider);
    _floor.text = c?.floor ?? '';
    _note.text = c?.note ?? '';
  }

  @override
  void dispose() {
    _floor.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['pins'];

  @override
  void drawOnMap() {
    final c = ref.read(parkedProvider), me = ref.read(meProvider).at;
    if (c == null) return hands.wipe(overlays);
    hands
      ..mark([Pin(c.at, icon: 'parking', id: 'car')])
      ..fit([c.at, if (me != null && metresBetween(me, c.at) < 20000) me], most: 17);
  }

  Future<void> _photo() async {
    final box = ProviderScope.containerOf(context, listen: false);
    try {
      final phone = Platform.isAndroid || Platform.isIOS;
      final f = await ImagePicker().pickImage(
        source: phone ? ImageSource.camera : ImageSource.gallery,
        maxWidth: 1600,
        imageQuality: 82,
      );
      if (f == null) return;
      final name = 'parked-${Clock.unix}.jpg';
      await File(f.path).copy('${Folder.folder('photos').path}/$name');
      final c = box.read(parkedProvider);
      if (c != null) box.read(parkedProvider.notifier).change(c.copy(photo: name));
    } on Object catch (e) {
      Log.warn('parked', e);
      if (mounted) showYfToast(context, w('No photo came. Is the camera allowed?'));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(parkedProvider, (_, _) => redraw());
    final c = ref.watch(parkedProvider), p = context.yf, m = ref.watch(amountsProvider);
    final me = ref.watch(meProvider.select((x) => x.at)), n = ref.read(parkedProvider.notifier);
    if (c == null) {
      return MapPage(
        head: PageTop(w('Where I parked')),
        children: [
          YfEmpty(
            icon: Ph.letterCircleP,
            title: w('No car is kept'),
            detail: me == null
                ? w('yfgo does not know where you are now.')
                : w('Tap when you leave it, and you find back to the metre.'),
            action: me == null
                ? null
                : YfPrimaryButton(
                    label: w('It stands here'),
                    icon: Ph.mapPin,
                    onTap: () {
                      n.here(me);
                      _read();
                    },
                  ),
          ),
          const _Notice(),
        ],
      );
    }
    final left = c.until - Clock.unix;
    final photo = c.photo.isEmpty ? null : File('${Folder.folder('photos').path}/${c.photo}');
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          PageTop(
            w('Where I parked'),
            actions: [
              YfIconButton(
                icon: Ph.trash,
                label: w('Forget it'),
                onTap: () {
                  n.forget();
                  _read();
                },
              ),
            ],
          ),
          Text(
            [
              if (me != null) m.way(metresBetween(me, c.at)),
              w('since {time}', {'time': _since(m.hour(c.when), m.day(c.when), c.when)}),
              if (c.byItself) w('noticed by itself'),
            ].join(', '),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
        ],
      ),
      bottom: YfPrimaryButton(
        label: w('Walk there'),
        icon: Ph.personSimpleWalk,
        onTap: () => Directions.open(context, c.spot, by: YfBy.walk),
      ),
      children: [
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Text(
                c.until == 0
                    ? w('Is there a meter?')
                    : left > 0
                    ? w('The meter runs until {time}', {'time': m.hour(c.until)})
                    : w('The meter ran out at {time}', {'time': m.hour(c.until)}),
                style: YfType.strong.copyWith(color: c.until > 0 && left < 600 ? p.warn : p.ink),
              ),
              YfChips<int>(
                inCard: true,
                value: -1,
                choices: [
                  for (final x in const [30, 60, 120, 240]) YfChoice(x, m.time(x * 60)),
                  if (c.until > 0) YfChoice(0, w('No meter')),
                ],
                onChanged: n.meter,
              ),
              if (c.until > 0 && left > 0)
                Text(w('I tell you ten minutes before.'), style: YfType.caption.copyWith(color: p.inkSoft)),
            ],
          ),
        ),
        YfField(
          controller: _floor,
          onPage: true,
          icon: Ph.stairs,
          hint: w('Floor and number: -2, C 14'),
          onChanged: (t) => n.change(ref.read(parkedProvider)!.copy(floor: t)),
        ),
        YfField(
          controller: _note,
          onPage: true,
          icon: Ph.pencilSimple,
          hint: w('Something to remember'),
          onChanged: (t) => n.change(ref.read(parkedProvider)!.copy(note: t)),
        ),
        if (photo != null && photo.existsSync())
          ClipRRect(
            borderRadius: BorderRadius.circular(YfRadii.card),
            child: Image.file(photo, height: 220, fit: BoxFit.cover, semanticLabel: w('Your photo of the place')),
          ),
        YfQuietButton(
          label: photo == null ? w('Take a photo') : w('Take another photo'),
          icon: Ph.camera,
          onPage: true,
          onTap: _photo,
        ),
        const _Notice(),
      ],
    );
  }

  static String _since(String hour, String day, int when) => Clock.unix - when < 72000 ? hour : '$day, $hour';
}

/// How it is noticed that the car was left.
class _Notice extends ConsumerStatefulWidget {
  const _Notice();
  @override
  ConsumerState<_Notice> createState() => _NoticeState();
}

class _NoticeState extends ConsumerState<_Notice> {
  /// Paired devices, while one is chosen.
  List<(String, String)>? _paired;

  @override
  Widget build(BuildContext context) {
    final s = ref.read(settingsProvider.notifier), car = ref.watch(setting(carBluetooth));
    return YfCard.rows([
      YfSwitchRow(
        icon: Ph.eye,
        title: w('Notice it by itself'),
        detail: w('At the end of a drive with yfgo'),
        value: ref.watch(setting(noticeParked)),
        onChanged: (x) => s.put(noticeParked, x),
      ),
      if (Platform.isAndroid) ...[
        YfRow(
          icon: Ph.bluetooth,
          title: car.isEmpty ? w('Choose the Bluetooth of your car') : car['name'] as String? ?? w('Your car'),
          detail: car.isEmpty
              ? w('When it goes away, the car stands there. Also with yfgo closed.')
              : w('When it goes away, the place is kept'),
          trailing: car.isEmpty
              ? null
              : YfIconButton(icon: Ph.x, label: w('Another car'), onTap: () => CarGone.choose(ref, null)),
          onTap: car.isEmpty ? _look : null,
        ),
        for (final d in _paired ?? const <(String, String)>[])
          YfRow(
            icon: Ph.bluetooth,
            title: d.$2,
            onTap: () {
              CarGone.choose(ref, d);
              setState(() => _paired = null);
            },
          ),
      ],
    ]);
  }

  Future<void> _look() async {
    final l = await CarGone.paired();
    if (!mounted) return;
    if (l.isEmpty) showYfToast(context, w('No device is paired, or yfgo may not see them.'));
    setState(() => _paired = l);
  }
}
