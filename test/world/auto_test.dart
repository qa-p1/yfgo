import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/location.dart';
import 'package:yfgo/core/log.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/world/auto.dart';
import 'package:yfgo/world/download.dart';
import 'package:yfgo/world/online.dart';
import 'package:yfgo/world/regions.dart';

import '../app.dart';
import '../net.dart';
import 'little_world.dart';

void main() {
  final here = Here(delhi, when: Clock.unix.toDouble(), off: 10);

  test('the area around you comes only when all of the rule is true', () {
    bool ask({
      bool on = true,
      bool slow = true,
      bool may = true,
      Here? at,
      NoHere no = NoHere.none,
      bool covered = false,
    }) => wantsArea(on: on, slow: slow, mayLoad: may, here: at ?? here, no: no, covered: covered);
    expect(ask(), isTrue);
    expect(ask(on: false), isFalse, reason: 'switched off');
    expect(ask(slow: false), isFalse, reason: 'streaming is good enough');
    expect(ask(may: false), isFalse, reason: 'mobile data, or only offline');
    expect(ask(no: NoHere.notAsked), isFalse, reason: 'without a permission nothing happens');
    expect(ask(covered: true), isFalse);
    expect(
      ask(at: Here(delhi, when: Clock.unix - 9000, off: 10)),
      isFalse,
      reason: 'where you were, not where you are',
    );
    expect(ask(at: Here(delhi, when: Clock.unix.toDouble(), off: 5000)), isFalse);
  });

  testWidgets('a slow map brings the area by itself, once, and the switch ends it', (tester) async {
    final net = FakeNet(littleWorld());
    final box = await pumpApp(tester, region: false, overrides: [net.override]);
    await settle(tester);
    expect(box.read(downloadsProvider), isEmpty);
    box.read(onlinePiecesProvider).slow.value = true;
    bool whole() => box.read(regionsProvider).any((r) => r.parts.containsKey(Part.limits));
    for (var i = 0; i < 12 && !whole(); i++) {
      await settle(tester, rounds: 20);
    }
    expect(
      whole(),
      isTrue,
      reason:
          '${box.read(downloadsProvider).map((l) => '${l.stage} ${l.part} ${l.done} ${l.why}')} ${Log.last.reversed.take(5)}',
    );
    await settle(tester);
    final r = box.read(regionsProvider).single;
    expect((r.auto, r.name), (true, 'Around you'));
    expect(r.parts.keys.toSet(), {Part.map, Part.places, Part.routes, Part.limits});
    // It is there, so nothing more comes.
    await box.read(autoProvider).look();
    await settle(tester);
    expect(box.read(downloadsProvider), isEmpty);
    expect(box.read(regionsProvider).length, 1);
    box.read(settingsProvider.notifier).put(autoArea, false);
    await settle(tester);
    expect(box.read(regionsProvider).length, 1, reason: 'what is there stays');
  });

  testWidgets('without the permission nothing is loaded', (tester) async {
    final net = FakeNet(littleWorld());
    final box = await pumpApp(tester, region: false, at: null, overrides: [net.override]);
    box.read(onlinePiecesProvider).slow.value = true;
    await settle(tester, rounds: 20);
    expect(box.read(downloadsProvider), isEmpty);
    expect(box.read(regionsProvider), isEmpty);
  });
}
