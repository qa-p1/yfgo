import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/countries.dart';
import '../core/entries.dart';
import '../core/light.dart';
import '../core/location.dart';
import '../core/open.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/tones.dart';
import '../core/words/words.dart';
import '../map/yf_map.dart';
import '../world/area_online.dart';
import '../world/heights.dart';
import 'person.dart';

/// Numbers that the open list has in the wrong order or not at all: one for everything in India, the ambulances of Switzerland,
/// Japan and Sri Lanka.
const _sure = <String, Map<String, String>>{
  'IN': {'all': '112', 'doctor': '108'},
  'AU': {'all': '000'},
  'CH': {'doctor': '144'},
  'JP': {'doctor': '119'},
  'LK': {'doctor': '1990'},
};

/// The numbers to show: `all`, `police`, `doctor`, `fire`, `mountain`, one each. 112 reaches help from a mobile phone in most of the
/// world, so it stands where nothing is known.
Map<String, String> helpNumbers(String country, Map<String, List<String>> list) {
  final own = _sure[country] ?? const <String, String>{};
  final l = {
    for (final k in const ['all', 'police', 'doctor', 'fire', 'mountain'])
      if (own[k] ?? list[k]?.firstOrNull case final String n) k: n,
  };
  return l.isEmpty ? const {'all': '112'} : l;
}

/// The help card: the numbers of the country, your place in every form that a rescuer may ask for, a light, a whistle, and a
/// message to the person you trust. Everything but the message works without internet.
class SosPage extends ConsumerStatefulWidget {
  const SosPage({super.key});
  @override
  ConsumerState<SosPage> createState() => _SosPageState();
}

class _SosPageState extends ConsumerState<SosPage> {
  final _whistle = Loop();
  bool _loud = false, _who = false;
  YfAddress? _address;
  late final _note = TextEditingController(text: ref.read(settingsProvider.notifier).get(helperNote));
  late final MeNow _me = ref.read(meProvider.notifier);

  @override
  void initState() {
    super.initState();
    _me.need(this, Need.guide);
    WidgetsBinding.instance.addPostFrameCallback((_) => _where());
  }

  @override
  void dispose() {
    _whistle.stop();
    _note.dispose();
    Future.microtask(() => _me.done(this));
    super.dispose();
  }

  Point get _at => ref.read(meProvider).at ?? ref.read(mapProvider).middle;

  Future<void> _where() async {
    final at = _at;
    try {
      final i = await ref.read(areaOnlineProvider).index(at), a = await i?.at(lon: at.$1, lat: at.$2);
      if (mounted) setState(() => _address = a);
    } on Object {
      // The numbers are what counts.
    }
  }

  void _blow() {
    setState(() => _loud = !_loud);
    _loud ? _whistle.play('whistle', whistle()) : _whistle.stop();
  }

  String _link(Point at) =>
      'https://www.openstreetmap.org/?mlat=${at.$2.toStringAsFixed(5)}&mlon=${at.$1.toStringAsFixed(5)}#map=17';

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), me = ref.watch(meProvider), at = me.at ?? _at;
    final code = yfZone(lon: at.$1, lat: at.$2, when: Clock.unix).country;
    final help = ref.watch(countriesProvider).value?[code]?.help ?? const <String, List<String>>{};
    final all = helpNumbers(code, help);
    final name = ref.watch(setting(personName)), phone = ref.watch(setting(personPhone));
    final high = ref.watch(heightAtProvider(at)).value;
    final forms = [
      (w('Degrees'), YfForm.degrees),
      (w('Degrees, minutes, seconds'), YfForm.seconds),
      if (code == 'IN') ('DIGIPIN', YfForm.digipin),
      ('Plus Code', YfForm.plus),
      ('UTM', YfForm.utm),
      ('MGRS', YfForm.mgrs),
    ];
    final degrees = yfWriteCode(lon: at.$1, lat: at.$2, form: YfForm.degrees);
    final here = me.here;
    return MapPage(
      head: PageTop(w('Help now')),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final (key, icon, word) in [
              ('all', Ph.phone, w('Emergency')),
              ('police', Ph.shieldCheck, w('Police')),
              ('doctor', Ph.firstAidKit, w('Ambulance')),
              ('fire', Ph.fire, w('Fire')),
              ('mountain', Ph.mountains, w('Mountain rescue')),
            ])
              if (all[key] case final String n) _Call(icon: icon, word: word, number: n, strong: key == all.keys.first),
          ],
        ),
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              Text(w('You are here'), style: YfType.caption.copyWith(color: p.inkSoft)),
              SelectableText(degrees, style: YfType.numberSmall.copyWith(color: p.ink, fontSize: 26)),
              if (_address?.line case final String line when line.isNotEmpty)
                SelectableText(line, style: YfType.strong.copyWith(color: p.ink, fontSize: 17)),
              Text(
                [
                  if (me.at == null) w('This is the middle of the map. yfgo does not know where you are.'),
                  if (here != null && here.off > 0) w('within {way}', {'way': a.way(here.off)}),
                  if (high != null) w('{n} above the sea', {'n': a.height(high)}),
                  if (here != null && here.old) w('{t} old', {'t': a.time((Clock.unix - here.when).toDouble())}),
                ].join(', '),
                style: YfType.body.copyWith(color: me.at == null ? p.warn : p.inkSoft),
              ),
              const SizedBox(height: 4),
              for (final (title, form) in forms.skip(1))
                if (yfWriteCode(lon: at.$1, lat: at.$2, form: form) case final String text when text.isNotEmpty)
                  YfPress(
                    onTap: () async {
                      await Clipboard.setData(ClipboardData(text: text));
                      if (context.mounted) showYfToast(context, w('Copied.'));
                    },
                    label: '$title $text',
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Row(
                        spacing: 10,
                        children: [
                          Expanded(
                            child: Text(title, style: YfType.caption.copyWith(color: p.inkSoft)),
                          ),
                          Flexible(
                            flex: 2,
                            child: Text(
                              text,
                              textAlign: TextAlign.end,
                              style: YfType.strong.copyWith(color: p.ink),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
          ),
        ),
        YfPrimaryButton(
          label: phone.isEmpty ? w('Send my place') : w('Write to {name}', {'name': name.isEmpty ? phone : name}),
          icon: Ph.paperPlaneTilt,
          onTap: () {
            final text = [
              w('I need help. I am here:'),
              degrees,
              if (_address?.line case final String l when l.isNotEmpty) l,
              _link(at),
            ].join('\n');
            phone.isEmpty ? sendOut(context, text: text) : writeTo(context, phone, text);
          },
        ),
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.megaphone,
            title: w('Whistle'),
            detail: w('Loud, three times and again. Turn the volume up.'),
            value: _loud,
            onChanged: (_) => _blow(),
          ),
          YfRow(
            icon: Ph.user,
            title: phone.isEmpty ? w('Choose the person you trust') : w('{name}, the person you trust', {'name': name}),
            detail: phone.isEmpty ? null : phone,
            onTap: () => setState(() => _who = !_who),
          ),
          if (hasPage(ref, '/safe/walk'))
            YfRow(icon: Ph.personSimpleWalk, title: w('Walk with me'), onTap: () => context.push('/safe/walk')),
        ]),
        const LightRow(),
        if (_who) const PersonCard(),
        YfField(
          controller: _note,
          hint: w('For a helper: blood group, allergies, medicine'),
          icon: Ph.note,
          onPage: true,
          onChanged: (x) => ref.read(settingsProvider.notifier).put(helperNote, x),
          onSubmitted: (_) => FocusScope.of(context).unfocus(),
        ),
        Text(
          w(
            'The numbers come from open lists and can be out of date. 112 works from a mobile phone in most countries.',
          ),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}

class _Call extends StatelessWidget {
  const _Call({required this.icon, required this.word, required this.number, required this.strong});
  final IconData icon;
  final String word, number;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final p = context.yf, ink = strong ? p.onAccent : p.ink;
    return YfPress(
      onTap: () => openOut(context, 'tel:${number.replaceAll(' ', '')}'),
      label: w('Call {name}, {n}', {'name': word, 'n': number}),
      color: strong ? p.accent : p.surface,
      radius: 20,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            Icon(icon, size: 22, color: ink),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(number, style: YfType.numberSmall.copyWith(color: ink, fontSize: 22)),
                Text(word, style: YfType.small.copyWith(color: ink)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
