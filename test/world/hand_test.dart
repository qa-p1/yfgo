import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/errors.dart';
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/net/lan.dart';
import 'package:yfgo/core/rust.dart';
import 'package:yfgo/world/hand.dart';
import 'package:yfgo/world/regions.dart';

import '../app.dart' show coreLibrary;

void main() {
  late Directory home, theirs;
  late Region mine;
  setUpAll(() async {
    HttpOverrides.global = null;
    await Core.open(library: coreLibrary);
  });
  setUp(() async {
    home = await Directory.systemTemp.createTemp('yfgo');
    Folder.root = home;
    theirs = Directory('${home.path}/theirs')..createSync();
    final to = Folder.folder('regions/delhi');
    for (final f in Directory('test/region/delhi').listSync().whereType<File>()) {
      f.copySync('${to.path}/${f.uri.pathSegments.last}');
    }
    mine = (await Regions.read([Folder.folder('regions')])).single;
  });
  tearDown(() => home.deleteSync(recursive: true));

  Future<void> same(Region a) async {
    expect((a.name, a.made), (mine.name, mine.made));
    expect(a.parts, mine.parts);
    for (final p in mine.parts.keys) {
      expect(await File(a.file(p)).readAsBytes(), await File(mine.file(p)).readAsBytes());
    }
  }

  test('offline-8: from one device to another over the same Wi-Fi, also after it broke off', () async {
    final give = await giveRegion(mine, host: '127.0.0.1');
    final t = await Taking.open(give.link, theirs);
    expect((t.name, t.size), ('Connaught Place', mine.size));
    // Half of the map came in an earlier try.
    final part = File('${theirs.path}/taken-${'delhi'.hashCode.toUnsigned(32).toRadixString(36)}/map.pmtiles');
    await part.parent.create(recursive: true);
    final all = await File(mine.file(Part.map)).readAsBytes();
    await part.writeAsBytes(all.sublist(0, all.length ~/ 2));
    var done = 0;
    await same(await t.run((d) => done = d));
    expect(done, mine.size);
    expect(give.bytes, lessThan(mine.size), reason: 'the half that was there did not come again');
    await give.close();
    await expectLater(Taking.open(give.link, theirs), throwsA(isA<AppFailure>()));
  });

  test('a wrong code gets nothing, and only files of the region are given', () async {
    final give = await giveRegion(mine, host: '127.0.0.1');
    final wrong = give.link.replace(path: '/111111');
    await expectLater(Taking.open(wrong, theirs), throwsA(isA<AppFailure>().having((e) => e.code, 'code', 'code')));
    final http = HttpClient();
    final r = await (await http.getUrl(give.link.replace(path: '${give.link.path}/..%2Fsettings.json'))).close();
    expect(r.statusCode, 404);
    http.close(force: true);
    await give.close();
  });

  test('addresses outside the house are refused', () {
    expect(isLan('192.168.1.4') && isLan('10.0.0.2') && isLan('172.20.1.1'), isTrue);
    expect(isLan('8.8.8.8') || isLan('172.32.0.1') || isLan('example.org'), isFalse);
    expect(() => LanTake(Uri.parse('http://8.8.8.8:80/123456')), throwsA(isA<AppFailure>()));
    expect(() => LanTake(Uri.parse('https://192.168.1.2/123456')), throwsA(isA<AppFailure>()));
  });

  test('offline-8: as one file on a stick', () async {
    final f = await packRegion(mine);
    expect(f.path, endsWith('Connaught Place.yfmap'));
    await same(await unpackRegion(f, theirs));
    expect(theirs.listSync().length, 1);
  });

  test('a file from somebody else that is broken, cut, or wants to write elsewhere', () async {
    final good = await (await packRegion(mine)).readAsBytes(), f = File('${home.path}/x.yfmap');
    Future<void> no(List<int> b) async {
      await f.writeAsBytes(b);
      await expectLater(unpackRegion(f, theirs), throwsA(isA<AppFailure>()));
      expect(theirs.listSync(), isEmpty);
    }

    await no([]);
    await no(utf8.encode('hello\n'));
    await no(good.sublist(0, good.length - 1000));
    final bad = [...good];
    for (var i = 200000; i < 200400; i++) {
      bad[i] ^= 0xff;
    }
    await no(bad);
    final end = good.indexOf(10), j = jsonDecode(utf8.decode(good.sublist(0, end))) as Map;
    (j['files'] as Map)['../../out'] = 5;
    await no([...utf8.encode('${jsonEncode(j)}\n'), ...good.sublist(end + 1)]);
    expect(File('${home.path}/out').existsSync(), isFalse);
    // Its number cannot choose the folder either.
    (j['files'] as Map).remove('../../out');
    (j['region'] as Map)['id'] = '../../../evil';
    await f.writeAsBytes([...utf8.encode('${jsonEncode(j)}\n'), ...good.sublist(end + 1)]);
    final r = await unpackRegion(f, theirs);
    expect(r.folder.parent.path, theirs.path);
  });
}
