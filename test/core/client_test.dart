import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/errors.dart';
import 'package:yfgo/core/net/asked.dart';
import 'package:yfgo/core/net/client.dart';

import '../net.dart';

void main() {
  late Directory d;
  setUp(() async => d = await Directory.systemTemp.createTemp());
  tearDown(() {
    Clock.now = DateTime.now;
    d.deleteSync(recursive: true);
  });
  final u = Uri.parse('https://a.b/c');

  test('the same question twice in its keep time asks once', () async {
    final net = FakeNet({'a.b/': 'hello'}), c = net.client(d);
    Future<Answer> ask() => c.get(u, why: Why.map, keep: const Duration(hours: 1));
    final two = await Future.wait([ask(), ask()]).timeout(const Duration(seconds: 3));
    expect(two.map((a) => a.text), ['hello', 'hello']);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((await ask()).kept, isTrue);
    expect(net.asked.length, 1);
    // Old: asked again. Without a connection the old one is still given.
    Clock.now = () => DateTime.now().add(const Duration(hours: 2));
    net.dead = true;
    expect((await ask()).text, 'hello');
  });

  test('"Only offline" throws before anything is asked', () async {
    final net = FakeNet({'a.b/': 'hello'})..offline = true, c = net.client(d);
    await expectLater(c.get(u, why: Why.map), throwsA(isA<OnlyOffline>()));
    await expectLater(c.get(u, why: Why.map, keep: const Duration(days: 1)), throwsA(isA<OnlyOffline>()));
    expect(net.asked, isEmpty);
  });

  test('what was switched off is not asked, and the rest goes on', () async {
    final net = FakeNet({'a.b/': 'hello'});
    final c = YfClient(offline: () => false, off: (why) => why == Why.review, make: net.http, folder: d);
    await expectLater(c.get(u, why: Why.review), throwsA(isA<SwitchedOff>()));
    expect(net.asked, isEmpty);
    expect((await c.get(u, why: Why.map)).text, 'hello');
  });

  test('who was asked today is written down and read again', () async {
    final net = FakeNet({'a.b/': 'hello'}), one = net.client(d), two = net.client(d);
    await one.get(u, why: Why.map);
    await one.get(u, why: Why.map);
    final kept = AskedDays.read(jsonDecode(jsonEncode(AskedDays.write(one.asked.value))) as Map<String, Object?>);
    await two.get(u, why: Why.map);
    two.askedBefore(kept);
    expect((two.asked.value.single.host, two.asked.value.single.times), ('a.b', 3));
    await two.get(u, why: Why.map);
    expect(two.asked.value.single.times, 4);
  });

  test('a redirect that is not followed says where it leads', () async {
    final net = FakeNet({
      'a.b/': (302, <int>[], {'location': 'https://x.y/z'}),
    });
    final a = await net.client(d).get(u, why: Why.link, follow: false);
    expect(a.headers['location'], 'https://x.y/z');
  });
}
