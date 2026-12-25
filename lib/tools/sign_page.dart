import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/picture_words.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/translate.dart';
import '../core/ui/chip.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';

/// Reads a sign, a menu or a timetable from a photo, and says it in the language of the person. All of it on the device.
class SignPage extends ConsumerStatefulWidget {
  const SignPage({super.key, this.words = ''});

  /// For tests: words as if they had been read.
  final String words;
  @override
  ConsumerState<SignPage> createState() => _SignPageState();
}

class _SignPageState extends ConsumerState<SignPage> {
  late String _words = widget.words;
  String _said = '', _from = '';
  List<String> _missing = const [];
  bool _busy = false;
  String? _path;
  AppFailure? _failure;

  Future<void> _take({required bool camera}) async {
    try {
      final String? path;
      if (Platform.isAndroid || Platform.isIOS) {
        path = (await ImagePicker().pickImage(source: camera ? ImageSource.camera : ImageSource.gallery))?.path;
      } else {
        path = (await FilePicker.pickFiles(type: FileType.image)).firstOrNull?.path;
      }
      if (path == null || !mounted) return;
      setState(() {
        _path = path;
        _busy = true;
        _failure = null;
        _words = _said = '';
        _missing = const [];
      });
      final read = await wordsIn(path);
      if (!mounted) return;
      setState(() => _words = read);
      if (read.isNotEmpty && Translate.can) await _translate();
    } on Object catch (e) {
      if (mounted) setState(() => _failure = AppFailure.of(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _translate({bool load = false}) async {
    final to = Words.language;
    _from = await Translate.languageOf(_words);
    if (_from.isEmpty || _from == to) return;
    final missing = await Translate.missing(_from, to);
    if (missing.isNotEmpty && !load) {
      if (mounted) setState(() => _missing = missing);
      return;
    }
    if (missing.isNotEmpty) await Translate.load(missing);
    final said = await Translate.say(_words, _from, to);
    if (!mounted) return;
    setState(() {
      _said = said;
      _missing = const [];
    });
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    try {
      await _translate(load: true);
    } on Object catch (e) {
      if (mounted) setState(() => _failure = AppFailure.of(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, phone = Platform.isAndroid || Platform.isIOS, off = ref.watch(setting(onlyOffline));
    return MapPage(
      rest: SheetRest.full,
      head: PageTop(w('Read a sign')),
      bottom: Row(
        spacing: 8,
        children: [
          Expanded(
            child: YfPrimaryButton(
              label: phone ? w('Take a photo') : w('Choose a picture'),
              icon: phone ? Ph.camera : Ph.image,
              onTap: _busy ? null : () => _take(camera: true),
            ),
          ),
          if (phone)
            Expanded(
              child: YfQuietButton(
                label: w('From photos'),
                icon: Ph.image,
                onPage: true,
                onTap: _busy ? null : () => _take(camera: false),
              ),
            ),
        ],
      ),
      children: [
        if (_path case final f?)
          ClipRRect(
            borderRadius: BorderRadius.circular(YfRadii.card),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: Image.file(File(f), fit: BoxFit.cover, width: double.infinity, cacheWidth: 1000),
            ),
          ),
        if (_failure case final f?) CalmCard(f.say, icon: Ph.warningCircle),
        if (_busy) const RowsComing(rows: 2),
        if (_words.isEmpty && !_busy && _failure == null)
          CalmCard(
            _path == null ? w('Signs, menus, timetables') : w('No words were found in this picture.'),
            icon: Ph.textAa,
            detail: w('The words are read on this device, and the picture goes nowhere.'),
          ),
        if (_said.isNotEmpty) _card(w('In your language'), _said, p),
        if (_missing.isNotEmpty && !_busy)
          CalmCard(
            w('To say this in your language the phone needs {n} MB once.', {'n': _missing.length * 30}),
            icon: Ph.translate,
            detail: off ? w('“Only offline” is on. Switch it off for this.') : null,
            action: off ? null : w('Load it'),
            onAction: _load,
          ),
        if (_words.isNotEmpty) ...[
          _card(w('What it says'), _words, p),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              MapChip(
                icon: Ph.magnifyingGlass,
                label: w('Find it on the map'),
                onTap: () => context.push('/search/picture', extra: _path),
              ),
              MapChip(
                icon: Ph.copy,
                label: w('Copy'),
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: _said.isEmpty ? _words : _said));
                  if (context.mounted) showYfToast(context, w('Copied'));
                },
              ),
            ],
          ),
        ],
        if (_said.isNotEmpty)
          Text(w('Translated on the phone by Google ML Kit'), style: YfType.caption.copyWith(color: p.inkSoft)),
      ],
    );
  }

  Widget _card(String title, String text, YfPalette p) => YfCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Text(title, style: YfType.caption.copyWith(color: p.inkSoft)),
        SelectableText(text, style: YfType.body.copyWith(color: p.ink, fontSize: 17)),
      ],
    ),
  );
}
