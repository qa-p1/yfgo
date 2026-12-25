import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/link.dart';
import '../core/link/live.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';

/// Salt and the mark of the number, never the number itself. Empty without a lock.
const _lock = Setting<List<String>>('diary.lock', []);

String _mark(String salt, String pin) =>
    YfRoom.open(secret: yfSecret(dice: [...utf8.encode('$salt $pin'), ...List.filled(16, 7)]))?.tag() ?? '';

final diaryLockProvider = NotifierProvider<DiaryLock, bool>(DiaryLock.new);

/// Whether the diary is open now. It closes when the app has been away.
class DiaryLock extends Notifier<bool> {
  int _wrong = 0;
  DateTime _until = DateTime(0);

  @override
  bool build() {
    // Two minutes in the pocket, and it is closed again.
    DateTime? away;
    final l = AppLifecycleListener(
      onHide: () => away = DateTime.now(),
      onShow: () {
        if (away != null && DateTime.now().difference(away!).inMinutes >= 2 && has) state = false;
      },
    );
    ref.onDispose(l.dispose);
    return !has;
  }

  bool get has => ref.read(settingsProvider.notifier).get(_lock).length == 2;

  /// Seconds to wait after too many wrong numbers.
  int get waits => _until.difference(DateTime.now()).inSeconds;

  bool open(String pin) {
    if (waits > 0) return false;
    final l = ref.read(settingsProvider.notifier).get(_lock);
    if (l.length == 2 && _mark(l[0], pin) != l[1]) {
      if (++_wrong >= 5) _until = DateTime.now().add(Duration(seconds: 30 * (_wrong - 4)));
      return false;
    }
    _wrong = 0;
    return state = true;
  }

  void set(String pin) {
    final salt = LiveNow.newSecret();
    ref.read(settingsProvider.notifier).put(_lock, [salt, _mark(salt, pin)]);
  }

  void take() => ref.read(settingsProvider.notifier).forget(_lock);
}

/// Asks for the number before a page of the diary is shown.
class Locked extends ConsumerWidget {
  const Locked({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref.watch(diaryLockProvider) ? child : const _Ask();
}

class _Ask extends ConsumerStatefulWidget {
  const _Ask();
  @override
  ConsumerState<_Ask> createState() => _AskState();
}

class _AskState extends ConsumerState<_Ask> {
  final _pin = TextEditingController();
  String _no = '';

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  void _try(String s) {
    final l = ref.read(diaryLockProvider.notifier);
    if (l.open(s)) return FocusScope.of(context).unfocus();
    _pin.clear();
    setState(() => _no = l.waits > 0 ? w('Wait {n} seconds.', {'n': l.waits}) : w('That is not the number.'));
  }

  @override
  Widget build(BuildContext context) => MapPage(
    head: PageTop(w('Diary')),
    children: [
      Icon(Ph.lock, size: 40, color: context.yf.inkSoft),
      YfField(
        controller: _pin,
        hint: w('Your number'),
        icon: Ph.password,
        onPage: true,
        autofocus: true,
        keyboard: TextInputType.number,
        onSubmitted: _try,
      ),
      if (_no.isNotEmpty) Text(_no, style: YfType.body.copyWith(color: context.yf.warn)),
      YfPrimaryButton(label: w('Open'), onTap: () => _try(_pin.text)),
    ],
  );
}
