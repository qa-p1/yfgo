import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/lists.dart';
import 'package:yfgo/core/parked.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/yours.dart';
import 'package:yfgo/home_screen.dart';

import '../app.dart';
import '../net.dart';

const _home = Spot(at: (77.2295, 28.6129), name: 'India Gate (east)', kind: 'house');
const _cafe = Spot(at: (77.2195, 28.6330), name: 'Tea & more', kind: 'cafe');

void main() {
  test('a link to a place can be read by every map app', () {
    final u = Uri.parse(placeLink(_home));
    expect(u.scheme, 'geo');
    expect(u.toString(), startsWith('geo:28.612900,77.229500?q=28.612900,77.229500(India%20Gate%20%20east)'));
  });

  testWidgets('system-1: the widgets get the way home, the car, and the first list', (t) async {
    final box = await pumpApp(t, overrides: [FakeNet().override]);
    HomeScreen.watch(box);
    late List<GlanceRow> rows;
    late String list;
    await t.runAsync(() async {
      await box.read(yourPlaces).set(_home, {'role': 'home'});
      final id = await box.read(placeLists).make('Tea');
      await box.read(yourPlaces).set(_cafe, {
        'lists': [id],
      });
    });
    box.read(parkedProvider.notifier).here(delhi);
    await untilTrue(t, () => box.read(roleProvider('home')) != null && box.read(listsProvider).isNotEmpty);
    await untilTrue(t, () => box.read(yourPlacesProvider).length == 2);
    await t.runAsync(() async {
      rows = await glanceRows(box);
      final (name, l) = listRows(
        box.read(listsProvider),
        box.read(yourPlacesProvider),
        delhi,
        box.read(amountsProvider),
      );
      list = '$name: ${l.map((r) => r.title)}';
    });
    expect(rows.first.title, 'Home');
    expect(rows.first.under, contains('by car'));
    expect(rows.first.link, 'yfgo://home');
    expect(rows.last.title, 'My car');
    expect(list, 'Tea: (Tea & more)');
  });

  testWidgets('the small map is drawn from what is saved', (t) async {
    await pumpApp(t, overrides: [FakeNet().override]);
    await t.runAsync(() async {
      final f = await glanceMap(delhi, dark: true);
      expect(f!.lengthSync(), greaterThan(20000));
    });
  });
}
