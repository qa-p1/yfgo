import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show SizedBox;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/bridge/api/route.dart';
import 'package:yfgo/core/location.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/words/amounts.dart';
import 'package:yfgo/core/yours.dart';
import 'package:yfgo/guide/car_link.dart';
import 'package:yfgo/guide/car_map.dart';
import 'package:yfgo/guide/guide_service.dart';
import 'package:yfgo/guide/parts.dart';
import 'package:yfgo/guide/voice.dart';
import 'package:yfgo/map/yf_map.dart';

import '../app.dart';

const home = Spot(at: (77.2295, 28.6129), name: 'Our house', kind: 'house', source: 'you');

void main() {
  test('a way in the units of the car', () {
    const km = Amounts(), mi = Amounts(miles: true), yd = Amounts(miles: true, yards: true);
    expect(carWay(4, km), (4, 'm'));
    expect(carWay(83, km), (85, 'm'));
    expect(carWay(347, km), (350, 'm'));
    expect(carWay(999, km), (1, 'km'));
    expect(carWay(1449, km), (1.4, 'km'));
    expect(carWay(23400, km), (23, 'km'));
    expect(carWay(100, mi), (330, 'ft'));
    expect(carWay(100, yd), (110, 'yd'));
    expect(carWay(2414, mi), (1.5, 'mi'));
  });

  testWidgets('the car asks where to, and gets each turn', (tester) async {
    const car = MethodChannel('yfgo/car');
    final views = <Map<Object?, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(car, (c) async {
      if (c.method == 'view') views.add(c.arguments as Map);
      return c.method == 'ready' ? true : null;
    });
    CarLink.any = true;
    Voice.kept = [];
    addTearDown(() {
      CarLink.any = false;
      Voice.kept = null;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(car, null);
    });
    Future<Object?> tap(String method, [Object? with_]) async {
      Object? got;
      tester.binding.defaultBinaryMessenger
          .handlePlatformMessage(
            'yfgo/car',
            car.codec.encodeMethodCall(MethodCall(method, with_)),
            (d) => got = d == null ? null : car.codec.decodeEnvelope(d),
          )
          .ignore();
      await settle(tester, rounds: 30);
      return got;
    }

    final box = await pumpApp(tester);
    await settle(tester);
    expect(box.read(carProvider), isTrue, reason: 'the car was there first');
    expect(views.last['on'], isFalse);
    expect(views.last['at'], isNotNull);

    await tester.runAsync(() => box.read(yourPlaces).role(home, 'home'));
    await settle(tester);
    final places = await tap('places') as List;
    expect((places.first as Map)['title'], 'Home');
    expect((places.first as Map)['text'], contains('km'));

    expect(await tap('go', 0), isNull);
    expect(box.read(guideProvider)!.going.to.title, 'Our house');
    box.read(meProvider.notifier).hear(Here(delhi, when: DateTime.now().millisecondsSinceEpoch / 1000, off: 5));
    await settle(tester);
    final v = views.last, next = v['next']! as Map;
    expect(v['on'], isTrue);
    expect(YfAct.values.asNameMap(), contains(next['act']));
    expect('${next['words']}', isNotEmpty);
    expect((next['unit'], next['n']), isNot((null, null)));
    expect((v['near']! as List).length, greaterThan(4));
    expect(views.where((v) => v['far'] != null).length, 1, reason: 'the far part once for each way');

    await tap('quiet', true);
    expect(views.last['quiet'], isTrue);
    await tap('quiet', false);
    expect(views.last['quiet'], isFalse);
    await tap('end');
    expect(box.read(guideProvider), isNull);
    expect(views.last['on'], isFalse);

    // By voice: "Hey, go to Jantar Mantar".
    final found = await tap('search', 'jantar mantar') as List;
    expect('${(found.first as Map)['title']}', contains('Jantar Mantar'));
    expect(await tap('navigate', 'geo:28.6129,77.2295'), isNull);
    expect(box.read(guideProvider), isNotNull);
    await tap('end');
    await tap('connected', false);
    expect(box.read(carProvider), isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('the map on the screen of the car follows', (tester) async {
    YfMap.plain = true;
    await tester.pumpWidget(const ProviderScope(child: CarMapApp()));
    Future<void> say(String method, Object with_) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        CarMapApp.channel.name,
        CarMapApp.channel.codec.encodeMethodCall(MethodCall(method, with_)),
        (_) {},
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.byType(MeSign), findsNothing);
    await say('free', [0.4, 0.1, 0.05, 0.0]);
    await say('view', {
      'on': true,
      'version': 0,
      'at': [77.2167, 28.6315],
      'turn': 90.0,
      'zoom': 16.0,
      'tilt': 50.0,
      'accent': '#0A84C6',
      'near': [77.2167, 28.6315, 77.22, 28.63],
      'far': <double>[],
      'end': [77.2295, 28.6129],
    });
    final hands = tester.state<CarMapState>(find.byType(CarMapApp)).hands;
    expect('${hands.drawn['route']}', contains('77.22'));
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    final sign = tester.getCenter(find.byType(MeSign));
    expect(sign.dx, closeTo(size.width * (0.4 + 0.55 / 2), 2), reason: 'in the middle of what the bars leave free');
    expect(sign.dy, greaterThan(size.height * 0.55));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
