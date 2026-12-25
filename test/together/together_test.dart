import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/bridge/api/link.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/link/live.dart';
import 'package:yfgo/core/net/client.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/tell.dart';
import 'package:yfgo/core/tones.dart';
import 'package:yfgo/safe/sos_page.dart';
import 'package:yfgo/safe/walk_page.dart';
import 'package:yfgo/together/middle_page.dart';

import '../app.dart';
import '../net.dart';

/// A relay of Nostr in this test: it keeps the newest of each writer and room, and tells who listens.
class Relay {
  final kept = <String, Map<String, Object?>>{};
  final lines = <_Line>[];
  bool dead = false;
  int came = 0;

  WebSocket open() {
    if (dead) throw const SocketException('gone');
    final l = _Line(this);
    lines.add(l);
    return l;
  }

  void take(_Line from, String text) {
    final m = jsonDecode(text) as List;
    if (m[0] == 'EVENT') {
      came++;
      final e = (m[1] as Map).cast<String, Object?>();
      final room = ((e['tags']! as List).first as List)[1] as String;
      kept['$room ${e['pubkey']}'] = e;
      for (final l in lines) {
        if (l.rooms.contains(room)) l.hear(['EVENT', room, e]);
      }
    } else if (m[0] == 'REQ') {
      from.rooms.add('${m[1]}');
      kept.forEach((k, e) => k.startsWith('${m[1]} ') ? from.hear(['EVENT', m[1], e]) : null);
      from.hear(['EOSE', m[1]]);
    } else {
      from.rooms.remove(m[1]);
    }
  }
}

class _Line extends Stream<dynamic> implements WebSocket {
  _Line(this.relay);
  final Relay relay;
  final rooms = <String>{};
  final _out = StreamController<dynamic>();
  void hear(Object x) => _out.isClosed ? null : _out.add(jsonEncode(x));
  @override
  Duration? pingInterval;
  @override
  void add(dynamic data) => relay.take(this, data as String);
  @override
  Future<dynamic> close([int? code, String? reason]) async {
    relay.lines.remove(this);
    if (!_out.isClosed) unawaited(_out.close());
  }

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _out.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

/// The other person, with nothing but the link.
class Friend {
  Friend(this.relay, this.link) : room = YfRoom.open(secret: secretOf(link)!)!;
  final Relay relay;
  final String link;
  final YfRoom room;
  final writer = LiveNow.newSecret(32);

  List<Map<String, Object?>> get hears => [
    for (final e in relay.kept.values)
      if (room.read(event: jsonEncode(e)) case final h?)
        if (!h.text.contains(writer)) (jsonDecode(h.text) as Map).cast<String, Object?>(),
  ];

  void says(Map<String, Object?> what) {
    final e = room.write(
      writer: writer,
      dice: LiveNow.dice(44),
      at: Clock.unix,
      until: Clock.unix + 600,
      text: jsonEncode({'v': 1, 'w': writer, 't': Clock.unix, ...what}),
    )!;
    relay.take(_Line(relay), '["EVENT",$e]');
  }
}

void later(int seconds) {
  final t = Clock.now().add(Duration(seconds: seconds));
  Clock.now = () => t;
}

void main() {
  late Relay relay;
  setUp(() {
    relay = Relay();
    Tell.kept = [];
    Loop.kept = [];
  });
  tearDown(() {
    Clock.now = DateTime.now;
    Tell.kept = null;
    Loop.kept = null;
  });

  FakeNet net() => FakeNet();

  /// Everything ends, lines and timers too.
  Future<void> end(WidgetTester t, ProviderContainer box) async {
    await t.pumpWidget(const SizedBox());
    box.dispose();
    await t.pump(const Duration(seconds: 3));
  }

  Future<ProviderContainer> app(
    WidgetTester t,
    String route, {
    Object? extra,
    Size size = const Size(390, 1800),
  }) async {
    final box = await pumpApp(t, route: route, extra: extra, size: size, overrides: [net().override]);
    box.read(clientProvider).line = (_) async => relay.open();
    return box;
  }

  testWidgets('the secret is read from a link in the middle of a message, and from nothing else', (t) async {
    await app(t, '/share');
    final s = LiveNow.newSecret();
    expect(s.length, 22);
    expect(secretOf('Follow me\n${LiveRoom.page}#$s\nBye'), s);
    expect(secretOf('yfgo://live#$s'), s);
    expect(secretOf('https://www.google.com/maps/@28.6,77.2,15z'), isNull);
    expect(secretOf('${LiveRoom.page}#short'), isNull);
  });

  test('nonsense of a relay or of a friend never breaks anything', () {
    for (final x in ['', '7', '[]', '{"p":[1]}', '{"p":[500,1]}', '{"p":["a","b"]}', '{"d":[[["x"]]]}']) {
      final s = Someone.read(YfHeard(author: 'a', at: 1, text: x));
      expect(s?.at, isNull, reason: x);
    }
    final far = Someone.read(YfHeard(author: 'a', at: 1, text: jsonEncode({'n': 'x' * 900})))!;
    expect(far.name.length, 80);
  });

  test('safe-2: one number of each sort, the sure ones first, and 112 where nothing is known', () {
    expect(
      helpNumbers('IN', const {
        'police': ['100'],
        'all': ['108', '112'],
      }),
      {'all': '112', 'police': '100', 'doctor': '108'},
    );
    expect(helpNumbers('XX', const {}), {'all': '112'});
    expect(
      helpNumbers('US', const {
        'all': ['911'],
      }),
      {'all': '911'},
    );
  });

  test('the fairest place is the one that nobody has far', () {
    expect(unfair([600, 600]), lessThan(unfair([100, 1100])!));
    expect(unfair([600, 600]), lessThan(unfair([900, 900])!));
    expect(unfair([600, -1]), isNull);
    final m = middleOf([(0, 0), (0, 0.1), (0.1, 0)]);
    expect(m.$1, inInclusiveRange(0, 0.05));
    expect(m.$2, inInclusiveRange(0, 0.05));
  });

  testWidgets('together-1: the link holder sees where you are, and nobody after you stop', (t) async {
    final box = await app(t, '/share');
    await t.tap(find.text('Make a link'));
    await settle(t);
    final r = box.read(liveProvider).rooms.single, friend = Friend(relay, r.link);
    await untilTrue(t, () => friend.hears.isNotEmpty);
    expect((friend.hears.single['p']! as List).first, closeTo(delhi.$1, 1e-4));
    // The relay saw no place, no name and no secret.
    expect(jsonEncode(relay.kept.values.toList()), isNot(contains(r.secret)));
    expect(jsonEncode(relay.kept.values.toList()), isNot(contains('77.2')));
    // The friend shares too: a dot, a row.
    friend.says({
      'n': 'Asha',
      'p': [77.21, 28.62],
    });
    await until(t, find.text('Asha'));
    await t.tap(find.text('Stop sharing'));
    await settle(t);
    expect(find.text('This has ended.'), findsOneWidget);
    expect(friend.hears.single['end'], isTrue);
    expect(friend.hears.single['p'], isNull);
    await t.pump(const Duration(seconds: 3));
    expect(box.read(liveProvider).rooms, isEmpty);
    await end(t, box);
  });

  testWidgets('together-1: it ends by itself, also when the app was closed in between', (t) async {
    final box = await app(t, '/share');
    final live = box.read(liveProvider.notifier);
    final r = live.start(time: const Duration(minutes: 15));
    await settle(t);
    final friend = Friend(relay, r.link);
    expect(friend.hears, isNotEmpty);
    live.change(r.copy(until: Clock.unix - 1));
    await t.pump(const Duration(seconds: 11));
    await t.pump(const Duration(seconds: 3));
    expect(box.read(liveProvider).rooms, isEmpty);
    expect(friend.hears.single['end'], isTrue);
    await end(t, box);
  });

  testWidgets('together-4: a friend opens the link of a meeting and sees the place and the time', (t) async {
    final box = await app(t, '/share');
    final secret = LiveNow.newSecret(), host = Friend(relay, '${LiveRoom.page}#$secret');
    host.says({
      'n': 'Ravi',
      'p': [77.2, 28.63],
      'r': {
        'u': Clock.unix + 7200,
        'f': 'meet',
        't': 'Lunch',
        'i': Clock.unix + 3600,
        'p': const Spot(at: (77.219, 28.633), name: 'Coffee Home').toJson(),
      },
    });
    await t.enterText(find.byType(EditableText).last, '${LiveRoom.page}#$secret');
    await t.tap(find.text('Open the link'));
    await until(t, find.text('Ravi'));
    expect(find.text('Lunch'), findsWidgets);
    // Who only looks is not seen.
    expect(host.hears.where((x) => x['p'] != null), isEmpty);
    expect(box.read(liveProvider).rooms.single.shows, isFalse);
    await end(t, box);
  });

  testWidgets('a relay that is away comes back and hears the last word', (t) async {
    relay.dead = true;
    final box = await app(t, '/share');
    final r = box.read(liveProvider.notifier).start(time: const Duration(hours: 1));
    await settle(t);
    expect(box.read(liveProvider).there, isFalse);
    relay.dead = false;
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    await settle(t);
    expect(box.read(liveProvider).there, isTrue);
    expect(Friend(relay, r.link).hears, isNotEmpty);
    await end(t, box);
  });

  testWidgets('safe-1: it asks when you stand for long, and tells the other one when nobody answers', (t) async {
    final box = await app(t, '/safe/walk');
    final walk = box.read(walkProvider.notifier), r = walk.start(null), friend = Friend(relay, r.link);
    await settle(t);
    walk.look();
    expect(box.read(walkProvider).now, WalkState.walks);
    later(WalkNow.still + 1);
    walk.look();
    await settle(t);
    expect(find.text('Is all well?'), findsOneWidget);
    expect(Tell.kept!.single.$3, 'Is all well?');
    expect(friend.hears.single['st'], 'asked');
    await t.tap(find.text('All is well'));
    await settle(t);
    expect(friend.hears.single['st'], 'ok');
    // Again, and this time nobody answers.
    later(WalkNow.still + 1);
    walk.look();
    later(WalkNow.answer + 1);
    walk.look();
    await settle(t);
    expect(friend.hears.single['st'], 'no answer');
    expect(Loop.kept, ['whistle']);
    await t.tap(find.textContaining('I am there'));
    await settle(t);
    expect(friend.hears.single['end'], isTrue);
    expect(friend.hears.single['st'], 'there');
    Clock.now = DateTime.now;
    await end(t, box);
  });

  testWidgets('every page opens on the smallest phone with large words', (t) async {
    for (final r in ['/share', '/live', '/meet', '/middle', '/safe/walk', '/safe/call', '/sos']) {
      await pumpApp(t, route: r, size: const Size(320, 568), words: 1.6, overrides: [net().override]);
      await settle(t);
      expect(t.takeException(), isNull, reason: r);
      await t.pumpWidget(const SizedBox());
    }
  });
}
