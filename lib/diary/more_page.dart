import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/open.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import 'diary.dart';
import 'fog_page.dart' show aside;
import 'lock.dart';
import 'timeline.dart';

List<Seen> _read(String path) => readTimeline(File(path).readAsStringSync());

/// Bringing, locking and forgetting.
class DiaryMorePage extends ConsumerStatefulWidget {
  const DiaryMorePage({super.key});
  @override
  ConsumerState<DiaryMorePage> createState() => _DiaryMorePageState();
}

class _DiaryMorePageState extends ConsumerState<DiaryMorePage> {
  final _pin = TextEditingController();
  bool _busy = false, _asks = false, _sure = false;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _bring() async {
    final f = await fromDevice(context, () => FilePicker.pickFiles(type: FileType.any)), path = f?.firstOrNull?.path;
    if (path == null || !mounted) return;
    final diary = ref.read(diaryProvider.notifier);
    setState(() => _busy = true);
    try {
      final l = await aside(() => _read(path));
      if (l.isNotEmpty) await diary.bring(l);
      if (!mounted) return;
      final days = {for (final s in l) dayOf(s.when)}.length;
      showYfToast(
        context,
        l.isEmpty
            ? w('There is no Timeline in this file.')
            : wn(days, 'One day is here now.', '{n} days are here now.'),
      );
    } on Object {
      if (mounted) showYfToast(context, w('This file could not be read.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, on = ref.watch(setting(diaryOn)), days = ref.watch(diaryDaysProvider).value ?? const [];
    ref.watch(diaryLockProvider);
    final lock = ref.read(diaryLockProvider.notifier), has = lock.has;
    return MapPage(
      head: PageTop(w('Settings of the diary')),
      children: [
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.notebook,
            title: w('Remember where I was'),
            detail: wn(days.length, 'One day is written down', '{n} days are written down'),
            value: on,
            onChanged: (x) => ref.read(settingsProvider.notifier).put(diaryOn, x),
          ),
          YfSwitchRow(
            icon: Ph.lock,
            title: w('Lock it with a number'),
            detail: w('It closes when yfgo was away for two minutes'),
            value: has,
            onChanged: (x) {
              if (!x) lock.take();
              setState(() => _asks = x);
            },
          ),
        ]),
        if (_asks && !has)
          YfField(
            controller: _pin,
            hint: w('Choose a number of 4 to 8 digits'),
            icon: Ph.password,
            onPage: true,
            autofocus: true,
            keyboard: TextInputType.number,
            onSubmitted: (s) {
              FocusScope.of(context).unfocus();
              if (!RegExp(r'^\d{4,8}$').hasMatch(s)) return showYfToast(context, w('Four to eight digits.'));
              lock.set(s);
              _pin.clear();
              setState(() => _asks = false);
              showYfToast(context, w('Locked. Nobody can give you the number back, so keep it well.'));
            },
          ),
        YfSection(w('Bring your Google Timeline')),
        Text(
          w(
            'On Android: Settings, Location, Timeline, Export. On an iPhone: Google Maps, your picture, Your Timeline, the three dots, Settings, Export. Files of Google Takeout work too. Everything is read on this device.',
          ),
          style: YfType.body.copyWith(color: p.inkSoft),
        ),
        YfQuietButton(
          label: _busy ? w('Reading …') : w('Choose the file'),
          icon: Ph.file,
          onPage: true,
          onTap: _busy ? null : _bring,
        ),
        YfSection(w('Forget')),
        YfQuietButton(
          label: _sure ? w('Tap again to forget everything') : w('Forget the whole diary'),
          icon: Ph.trash,
          onPage: true,
          onTap: days.isEmpty
              ? null
              : () async {
                  if (!_sure) return setState(() => _sure = true);
                  await ref.read(diaryProvider.notifier).forgetAll();
                  if (!context.mounted) return;
                  setState(() => _sure = false);
                  showYfToast(context, w('It is forgotten.'));
                },
        ),
        Text(
          w('An hour or a place is forgotten in the day itself: tap a place there.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
