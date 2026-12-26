import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/sure.dart';

final _maps = NotifierProvider<_Maps, int>(_Maps.new);

class _Maps extends Notifier<int> {
  @override
  int build() => 1;
  void more() => state++;
}

final _slow = Completer<void>();
final _times = FutureProvider<int>((ref) async {
  final n = ref.watch(_maps);
  if (n == 1) await _slow.future;
  return n;
});

/// Asks like a finder does: with the ref of a provider that nobody listens to.
final _finder = Provider<Future<int> Function()>(
  (ref) =>
      () => ref.sure(_times.future),
);

void main() {
  test('a map that is saved while the timetables are opened leaves nobody waiting', () async {
    final box = ProviderContainer();
    addTearDown(box.dispose);
    final asked = box.read(_finder)();
    await pumpEventQueue();
    box.read(_maps.notifier).more();
    await pumpEventQueue();
    _slow.complete();
    expect(await asked.timeout(const Duration(seconds: 2)), 2);
  });
}
