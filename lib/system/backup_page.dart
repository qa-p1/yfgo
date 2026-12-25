import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/db/db.dart' hide Row;
import '../core/errors.dart';
import '../core/open.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';
import 'backup.dart';

/// Everything in one file that you own, and back again.
class BackupPage extends ConsumerStatefulWidget {
  const BackupPage({super.key});
  @override
  ConsumerState<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends ConsumerState<BackupPage> {
  final _word = TextEditingController(), _open = TextEditingController();
  Uint8List? _file;
  bool _busy = false;

  @override
  void dispose() {
    _word.dispose();
    _open.dispose();
    super.dispose();
  }

  Future<void> _do(Future<void> Function() what) async {
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      await what();
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _make() => _do(() async {
    final f = await ref.read(backupProvider).make(word: _word.text);
    if (!mounted) return;
    if (Platform.isAndroid || Platform.isIOS) return sendOut(context, files: [f.path]);
    final name = f.uri.pathSegments.last;
    if (await FilePicker.saveFile(fileName: name, bytes: await f.readAsBytes()) != null && mounted) {
      showYfToast(context, w('It is saved.'));
    }
  });

  Future<void> _choose() async {
    final path = await fromDevice(
      context,
      () async => (await FilePicker.pickFiles(type: FileType.any)).firstOrNull?.path,
    );
    if (path == null) return;
    if (!mounted) return;
    final b = File(path).readAsBytesSync();
    if (Backup.sealed(b)) {
      setState(() => _file = b);
    } else {
      await _do(() => _bring(b));
    }
  }

  Future<void> _bring(Uint8List b) async {
    if (!mounted) return;
    final backup = ref.read(backupProvider), word = _open.text, n = await backup.bring(b, word: word);
    if (!mounted) return;
    setState(() => _file = null);
    _open.clear();
    showYfToast(
      context,
      n == 0 ? w('Everything in it was here already.') : wn(n, 'One thing came back.', '{n} things came back.'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, bin = ref.watch(binProvider).value ?? const [], a = ref.watch(amountsProvider);
    return MapPage(
      head: PageTop(w('Backup')),
      children: [
        Text(
          w(
            'Your places, lists, trips, diary, photos, vehicles and settings in one file. It is a normal zip with open formats inside, so it is yours even without yfgo.',
          ),
          style: YfType.body.copyWith(color: p.inkSoft),
        ),
        YfField(controller: _word, hint: w('A word to seal it, or leave it empty'), icon: Ph.lock, obscure: true),
        YfPrimaryButton(label: w('Make the file'), icon: Ph.fileLock, busy: _busy, onTap: _busy ? null : _make),
        Text(
          w('Without the word nobody opens it again, you neither. Maps are not in it, they can be loaded again.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
        YfSection(w('Bring it back')),
        if (_file == null)
          YfQuietButton(label: w('Choose the file'), icon: Ph.folderOpen, onPage: true, onTap: _busy ? null : _choose)
        else ...[
          YfField(
            controller: _open,
            hint: w('The word of this file'),
            icon: Ph.lock,
            obscure: true,
            onSubmitted: (_) => _do(() => _bring(_file!)),
          ),
          YfPrimaryButton(
            label: w('Open it'),
            icon: Ph.lockOpen,
            busy: _busy,
            onTap: _busy ? null : () => _do(() => _bring(_file!)),
          ),
        ],
        Text(
          w('Nothing here is lost by it: of two versions the newer one stays.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
        YfSection(w('Changed in the last 30 days')),
        if (bin.isEmpty)
          CalmCard(w('Nothing was changed or removed.'), icon: Ph.trash)
        else
          RowsCard([
            for (final r in bin.take(60))
              PlainRow(
                lead: YfBadge(_icons[r['table']] ?? Ph.clock),
                title: PlainRow.titleText(context, _nameOf(r)),
                under: PlainRow.underText(context, '${a.day(r.changed ~/ 1000)}, ${a.hour(r.changed ~/ 1000)}'),
                onTap: () async {
                  await ref.read(dbProvider).undo(r.id);
                  if (context.mounted) showYfToast(context, w('It is as it was.'));
                },
              ),
          ]),
        if (bin.isNotEmpty)
          Text(w('A tap makes it as it was at that moment.'), style: YfType.caption.copyWith(color: p.inkSoft)),
      ],
    );
  }

  static const _icons = {
    'places': Ph.bookmarkSimple,
    'lists': Ph.listBullets,
    'trips': Ph.suitcase,
    'days': Ph.calendarBlank,
    'shapes': Ph.pencilSimple, //
    'alerts': Ph.bell, 'vehicles': Ph.car, 'tickets': Ph.ticket, 'tracks': Ph.path,
  };

  static String _nameOf(dynamic r) {
    final b = (r['body'] as Map).cast<String, Object?>(), s = b['spot'];
    for (final x in [b['own'], b['name'], b['title'], if (s is Map) s['name'], b['words'], b['text']]) {
      if (x is String && x.trim().isNotEmpty) return x.trim();
    }
    return w('Without a name');
  }
}
