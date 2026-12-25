import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/files.dart';
import '../core/errors.dart';
import '../core/lists.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../world/files.dart';

/// Your places as a file that every other map app reads.
class ExportPage extends ConsumerStatefulWidget {
  const ExportPage({super.key});
  @override
  ConsumerState<ExportPage> createState() => _ExportPageState();
}

class _ExportPageState extends ConsumerState<ExportPage> {
  /// Empty for all.
  String _list = '';
  bool _busy = false;

  List<YourPlace> _places() {
    final all = ref.watch(yourPlacesProvider), l = ref.watch(listsProvider).where((x) => x.id == _list).firstOrNull;
    return l == null ? all.where((y) => y.saved || y.role.isNotEmpty).toList() : placesOf(l, all, null);
  }

  Future<void> _do(YfFileForm form, List<YourPlace> l, String name, {required bool share}) async {
    setState(() => _busy = true);
    try {
      final lists = {for (final x in ref.read(listsProvider)) x.id: x};
      final layer = await YfLayer.make(
        name: name,
        lines: const [],
        marks: [
          for (final y in l)
            YfMark(
              lon: y.spot.at.$1,
              lat: y.spot.at.$2,
              name: y.title,
              text: [
                if (y.note.isNotEmpty) y.note,
                if (y.rating > 0) '${y.rating}/5',
                if (y.tags.isNotEmpty) y.tags.map((t) => '#$t').join(' '),
              ].join('\n'),
              color: '',
              sign: y.lists.map((i) => lists[i]?.name).nonNulls.firstOrNull ?? '',
              link: '',
            ),
        ],
      );
      final bytes = await layer.write(form: form), file = fileName(name, form);
      if (share) {
        await shareFile(file, bytes);
      } else if (await saveFile(file, bytes) && mounted) {
        showYfToast(context, w('{name} is saved.', {'name': file}));
      }
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, l = _places(), lists = ref.watch(listsProvider);
    final name = lists.where((x) => x.id == _list).firstOrNull?.name ?? w('My places');
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Save them as a file')),
          Text(wn(l.length, 'One place', '{n} places'), style: YfType.body.copyWith(color: p.inkSoft)),
        ],
      ),
      children: [
        if (lists.isNotEmpty)
          YfChips<String>(
            value: _list,
            choices: [YfChoice('', w('All')), for (final x in lists) YfChoice(x.id, x.name)],
            onChanged: (x) => setState(() => _list = x),
          ),
        YfCard.rows([
          for (final (form, title, about) in fileForms.take(4))
            YfRow(
              icon: Ph.fileArrowDown,
              title: title,
              detail: w(about),
              onTap: _busy || l.isEmpty ? null : () => _do(form, l, name, share: false),
              trailing: YfIconButton(
                icon: Ph.shareNetwork,
                label: w('Send {name}', {'name': title}),
                onTap: _busy || l.isEmpty ? null : () => _do(form, l, name, share: true),
              ),
            ),
        ]),
        Text(
          l.isEmpty
              ? w('Nothing is saved yet.')
              : w('Names, notes, stars and tags go along. Google Maps takes KML in “My Maps”.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
