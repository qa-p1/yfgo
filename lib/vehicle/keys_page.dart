import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/keys.dart';
import '../core/open.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/words.dart';

/// Free keys of your own, for what nobody gives without one. Each says what it is for and where to get it.
class KeysPage extends ConsumerStatefulWidget {
  const KeysPage({super.key});
  @override
  ConsumerState<KeysPage> createState() => _KeysPageState();
}

class _KeysPageState extends ConsumerState<KeysPage> {
  static const _all = [
    (tomtomKey, 'TomTom', 'Live traffic on the map and in times', 'https://developer.tomtom.com/'),
    (
      chargeMapKey,
      'Open Charge Map',
      'More chargers, prices and what works',
      'https://openchargemap.org/site/loginprovider/beginlogin',
    ),
    (tankerKey, 'Tankerkönig', 'Fuel prices in Germany', 'https://creativecommons.tankerkoenig.de/'),
  ];
  late final _texts = [
    for (final k in _all) TextEditingController(text: ref.read(settingsProvider.notifier).get(k.$1)),
  ];

  @override
  void initState() {
    super.initState();
    _texts;
  }

  @override
  void dispose() {
    for (final t in _texts) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, s = ref.read(settingsProvider.notifier);
    return MapPage(
      rest: SheetRest.full,
      head: PageTop(w('Keys')),
      children: [
        Text(
          w('yfgo works without any of them. A key stays on this device and goes only to the one it is from.'),
          style: YfType.body.copyWith(color: p.inkSoft),
        ),
        for (final (i, (key, name, about, from)) in _all.indexed)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                YfRow(
                  icon: Ph.key,
                  title: name,
                  detail: w(about),
                  trailing: ref.watch(setting(key)).isEmpty
                      ? null
                      : YfIconButton(
                          icon: Ph.trash,
                          label: w('Remove the key of {name}', {'name': name}),
                          onTap: () {
                            _texts[i].clear();
                            s.forget(key);
                          },
                        ),
                ),
                YfField(
                  controller: _texts[i],
                  hint: w('Paste the key'),
                  obscure: true,
                  onChanged: (t) => t.trim().isEmpty ? s.forget(key) : s.put(key, t.trim()),
                ),
                YfQuietButton(
                  label: w('Get one for free'),
                  icon: Ph.arrowSquareOut,
                  onTap: () => openOut(context, from),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
