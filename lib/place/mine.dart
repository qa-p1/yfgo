import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/db/db.dart' show Db;
import '../core/entries.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/leave.dart';
import '../core/lists.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/ui/place_row.dart';

/// Your note and photos of a place: gate code, best table, what you ordered. Only on this device.
class MineCard extends ConsumerStatefulWidget {
  const MineCard({super.key, required this.spot});
  final Spot spot;
  @override
  ConsumerState<MineCard> createState() => _MineCardState();
}

class _MineCardState extends ConsumerState<MineCard> {
  final _note = TextEditingController();
  Timer? _keep;

  /// The note as the row had it last, and what this field wrote itself. A row that is still on its way must not bring old words
  /// back into the field.
  String? _seen;
  final _wrote = <String>[];
  late final YourPlaces _yours;

  @override
  void initState() {
    super.initState();
    _yours = ref.read(yourPlaces);
  }

  @override
  void dispose() {
    // What was typed last is kept also when the page closes at once.
    if (_keep?.isActive ?? false) _write();
    _keep?.cancel();
    _note.dispose();
    super.dispose();
  }

  void _write() {
    final t = _note.text.trim();
    if (t == (_wrote.lastOrNull ?? _seen ?? '')) return;
    _wrote.add(t);
    _yours.set(widget.spot, {'note': t}).ignore();
  }

  Future<void> _photo(ImageSource from) async {
    final yours = _yours, spot = widget.spot;
    final box = ProviderScope.containerOf(context, listen: false);
    try {
      final f = await ImagePicker().pickImage(source: from, maxWidth: 2400, imageQuality: 88);
      if (f == null) return;
      final end = f.name.contains('.') ? f.name.split('.').last.toLowerCase() : 'jpg';
      final name = '${Db.newId()}.${RegExp(r'^[a-z0-9]{2,5}$').hasMatch(end) ? end : 'jpg'}';
      await File(f.path).copy('${Folder.folder('photos').path}/$name');
      final old = box.read(yourPlaceProvider(spot))?.photos ?? const <String>[];
      await yours.set(spot, {
        'photos': [...old, name],
      });
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mine = ref.watch(yourPlaceProvider(widget.spot)), note = mine?.note ?? '';
    if (_seen != note && !(_keep?.isActive ?? false)) {
      _seen = note;
      if (!_wrote.contains(note)) {
        // Changed somewhere else.
        _wrote.clear();
        if (_note.text.trim() != note) _note.text = note;
      } else if (note == _wrote.last) {
        _wrote.clear();
      }
    }
    final phone = Platform.isAndroid || Platform.isIOS;
    final said = [
      if (mine != null && mine.rating > 0) wn(mine.rating, '{n} star from you', '{n} stars from you'),
      for (final l in ref.watch(listsProvider))
        if (mine?.lists.contains(l.id) ?? false) l.name,
      for (final t in mine?.tags ?? const <String>[]) '#$t',
    ].join(', ');
    return YfCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          if (hasPage(ref, '/saved/choose'))
            PlainRow(
              lead: const YfBadge(Ph.listPlus),
              title: PlainRow.titleText(context, w('Lists, stars and tags')),
              under: said.isEmpty ? null : PlainRow.underText(context, said),
              onTap: () => context.push('/saved/choose', extra: widget.spot),
            ),
          Text(w('Your note'), style: YfType.strong.copyWith(color: context.yf.ink)),
          YfField(
            controller: _note,
            hint: w('Gate code, best table, what you ordered. Only you see it.'),
            lines: 3,
            onChanged: (_) {
              _keep?.cancel();
              _keep = Timer(const Duration(milliseconds: 700), _write);
            },
          ),
          Row(
            spacing: 8,
            children: [
              if (phone)
                Expanded(
                  child: YfQuietButton(
                    label: w('Take a photo'),
                    icon: Ph.camera,
                    onTap: () => _photo(ImageSource.camera),
                  ),
                ),
              Expanded(
                child: YfQuietButton(label: w('Add a photo'), icon: Ph.image, onTap: () => _photo(ImageSource.gallery)),
              ),
            ],
          ),
          YfSwitchRow(
            icon: Ph.check,
            title: w('You were here'),
            value: mine?.been ?? false,
            onChanged: (v) => _yours.set(widget.spot, {'been': v}).ignore(),
          ),
        ],
      ),
    );
  }
}

/// Gives a place the name that the person has for it: "mum", "the good dosa". Search finds it by that name first.
Future<void> nameIt(BuildContext context, Spot s) async {
  final ref = ProviderScope.containerOf(context, listen: false);
  final old = ref.read(yourPlaceProvider(s)), text = TextEditingController(text: old?.own ?? '');
  final yours = ref.read(yourPlaces);
  await showYfSheet<void>(
    context,
    builder: (context) {
      void keep(String v) {
        yours.set(s, {'own': v.trim()}).ignore();
        leave(context);
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 14,
        children: [
          Text(w('What do you call it?'), style: YfType.heading.copyWith(color: context.yf.ink)),
          YfField(controller: text, hint: w('Mum, the good dosa'), autofocus: true, onSubmitted: keep),
          PlainRow.underText(
            context,
            w('Say it or type it, and search finds this place first. Only on this device.'),
            lines: 3,
          ),
          YfPrimaryButton(label: w('Keep this name'), onTap: () => keep(text.text)),
          for (final (role, icon, label) in [
            ('home', Ph.house, w('This is home')),
            ('work', Ph.briefcase, w('I work here')),
          ])
            YfQuietButton(
              label: label,
              icon: icon,
              onTap: () {
                yours.role(s, role).ignore();
                leave(context);
              },
            ),
          if ((old?.own ?? '').isNotEmpty) YfQuietButton(label: w('Use its own name again'), onTap: () => keep('')),
        ],
      );
    },
  );
}
