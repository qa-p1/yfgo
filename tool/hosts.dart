// Asks every service of docs/sources.md one question, with the same code that the app runs, and says what came. Only in
// `.github/workflows/hosts.yml`, started by hand, because answers in tests are recorded and a service may change.
// Writes build/hosts.md. It fails only when more than a third of them do not answer: one that is down is no fault of ours.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/bridge/api/route.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/net/client.dart';
import 'package:yfgo/core/net/sources.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/rust.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/weather.dart' hide readAir;
import 'package:yfgo/map/compare_page.dart';
import 'package:yfgo/map/kinds.dart';
import 'package:yfgo/map/layers/air.dart';
import 'package:yfgo/map/layers/old_maps.dart';
import 'package:yfgo/map/layers/rain.dart';
import 'package:yfgo/outdoor/sea_page.dart';
import 'package:yfgo/place/reviews.dart';
import 'package:yfgo/place/street.dart';
import 'package:yfgo/search/online.dart';
import 'package:yfgo/trips/weather.dart';
import 'package:yfgo/world/far.dart';
import 'package:yfgo/world/heights.dart';
import 'package:yfgo/world/maker.dart';
import 'package:yfgo/world/rides.dart';
import 'package:yfgo/world/tile_at.dart';
import 'package:yfgo/world/ways.dart';
import 'package:yfgo/world/wiki.dart';

import '../test/app.dart' show coreLibrary;

const Point berlin = (13.4050, 52.5200), delhi = (77.2167, 28.6315), alps = (7.7491, 46.0207);

void main() {
  test('every service answers', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null; // the real network
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (_) async => ['wifi'],
    );
    Folder.root = await Directory.systemTemp.createTemp('yfgo');
    await Core.open(library: coreLibrary);
    Sources.read(await File('assets/sources.json').readAsString());
    Kinds.read(await File('assets/kinds.json').readAsString());
    await Settings.open();
    final box = ProviderContainer(retry: (_, _) => null);
    addTearDown(box.dispose);
    final c = box.read(clientProvider), never = Completer<void>().future;

    Future<String> picture(Uri u) async {
      final a = await c.get(u, why: Why.layer);
      if (a.status != 200) throw 'status ${a.status}';
      final b = a.bytes, png = b.length > 4 && b[1] == 0x50, jpg = b.length > 2 && b[0] == 0xff && b[1] == 0xd8;
      final webp = b.length > 12 && String.fromCharCodes(b.sublist(8, 12)) == 'WEBP';
      if (!png && !jpg && !webp) throw 'no picture: ${b.take(12).toList()}';
      return '${b.length} bytes, ${png ? 'png' : (jpg ? 'jpg' : 'webp')}';
    }

    Uri tile(String base, Point at, int z, {String end = '.png', bool yx = false}) {
      final (x, y) = tileOf(at, z);
      return Uri.parse(yx ? '$base/$z/$y/$x$end' : '$base/$z/$x/$y$end');
    }

    String some(Iterable<Object?> l, String what) => l.isEmpty ? throw 'nothing came' : '${l.length} $what';

    final asks = <String, Future<String> Function()>{
      'RainViewer': () async {
        final a = await c.get(RainFrames.about, why: Why.layer), f = RainFrames.read(a.json);
        final (x, y) = tileOf(berlin, 6);
        return '${some(f.frames, 'pictures')}, ${await picture(f.at(rainNow(f), 6, x, y))}';
      },
      'Open-Meteo air': () async {
        final l = airPoints(5, 22, 13), a = await c.get(airAddress(l), why: Why.layer);
        return some(readAir(a.json, l), 'of ${l.length} points');
      },
      'Weather': () async {
        final f = await askWeather(c, berlin);
        if (f.now?.air == null) throw 'no air';
        return '${some(f.hours, 'hours')} from ${f.from}, now ${f.now?.heat} degrees, air ${f.now?.air}';
      },
      'Sea': () async {
        final a = await c.get(seaAddress(18.9, 72.8), why: Why.weather);
        return some(readSea(a.json), 'hours');
      },
      'Weather of days': () async {
        final t = Clock.unix ~/ 86400, said = <String>[];
        for (final (old, from, to) in [(false, t, t + 14), (true, t - 364, t - 334)]) {
          final a = await c.get(daysAddress(28.6, 77.2, from, to, old: old), why: Why.weather);
          said.add(some(readDays(a.json, shift: 0), 'days'));
        }
        return said.join(', ');
      },
      'OpenHistoricalMap': () async {
        final (x, y) = tileOf(berlin, 10);
        final a = await c.get(oldAddress(10, x, y), why: Why.layer);
        if (a.status != 200) throw 'status ${a.status}';
        final text = latin1.decode(a.bytes);
        final had = {for (final l in oldStyle(1900)) ?l['source-layer']}, here = had.where((n) => text.contains('$n'));
        return '${a.bytes.length} bytes, layers $here, not here ${had.difference(here.toSet())}, '
            'dates ${text.contains('start_decdate')}';
      },
      'NASA GIBS': () => picture(dayFromSpace(DateTime.utc(2026, 12, 1), 6, 34, 21)),
      'EOX': () {
        final (x, y) = tileOf(berlin, 12);
        return picture(satelliteAddress(12, x, y));
      },
      'Mapterhorn tiles': () {
        final (x, y) = tileOf(alps, 11);
        return picture(heightAddresses(11, x, y).first);
      },
      'AWS heights': () {
        final (x, y) = tileOf(alps, 11);
        return picture(heightAddresses(11, x, y).last);
      },
      'Mapterhorn planet': () async {
        final p = await FarPlanet.open(c, FarSet.one(heightsFile), name: 'heights-try');
        final (x, y) = tileOf(alps, 11);
        final b = await p.piece(11, x, y);
        return '${b?.length} bytes of zoom 11';
      },
      'Waymarked Trails': () => picture(tile('https://tile.waymarkedtrails.org/hiking', alps, 12)),
      'Waymarked cycling': () => picture(tile('https://tile.waymarkedtrails.org/cycling', berlin, 12)),
      'Waymarked slopes': () => picture(tile('https://tile.waymarkedtrails.org/slopes', alps, 12)),
      'OpenSeaMap': () => picture(tile('https://tiles.openseamap.org/seamark', (9.93, 53.54), 12)),
      'OpenRailwayMap': () => picture(tile('https://a.tiles.openrailwaymap.org/standard', berlin, 12)),
      'Panoramax pieces': () async {
        final (x, y) = tileOf((2.35, 48.86), 14);
        final a = await c.get(Uri.parse('https://api.panoramax.xyz/api/map/14/$x/$y.mvt'), why: Why.layer);
        final t = latin1.decode(a.bytes);
        return 'status ${a.status}, ${a.bytes.length} bytes, sequences ${t.contains('sequences')}, '
            'pictures ${t.contains('pictures')}';
      },
      'Panoramax photos': () async => some(await StreetPhotos(c).near((2.35, 48.86)), 'photos'),
      'Photon': () async {
        final l = await OnlineSearch(c).photon('brandenburger tor', berlin, 'en', never);
        return '${some(l, 'places')}, first ${l.first.name} ${l.first.kind}';
      },
      'Nominatim': () async {
        final l = await OnlineSearch(c).nominatim('Unter den Linden 77, Berlin', berlin, 'en');
        return '${some(l, 'places')}, first ${l.first.name} ${l.first.street}';
      },
      'Wikidata': () async => '${(await Wiki(c).item('Q82425', ['en', 'hi'])).$1}',
      'Wikipedia': () async => '${(await Wiki(c).summary('en', 'Brandenburg Gate'))?.text.length} letters',
      'Wikipedia near': () async => some(await Wiki(c).articles('en', berlin), 'articles'),
      'Commons near': () async => some(await Wiki(c).around(berlin), 'photos'),
      'Mangrove': () async =>
          '${(await Mangrove(c).read(const Spot(at: (13.3777, 52.5163), name: 'Brandenburger Tor'))).length} reviews',
      'Valhalla': () async {
        final l = await box
            .read(wayFinderProvider)
            .far(const WayAsk(stops: [berlin, (13.3777, 52.5163)], by: YfBy.walk));
        return '${some(l, 'ways')}, ${l.first.metres.round()} m in ${l.first.seconds.round()} s';
      },
      'Transitous': () async {
        final f = box.read(rideFinderProvider);
        final l = await f.far(f.ask(berlin, (13.2846, 52.5074), when: Clock.unix));
        return some(l, 'rides');
      },
      'Transitous boards': () async =>
          some(await box.read(rideFinderProvider).farBoards(berlin, Clock.unix, 600, 3), 'boards'),
    };
    final lines = ['| Service | Answer |', '|---|---|'];
    var bad = 0;
    for (final MapEntry(key: n, value: f) in asks.entries) {
      String said;
      try {
        said = await f().timeout(const Duration(seconds: 40));
      } on Object catch (e) {
        bad++;
        said = 'FAILED: $e';
      }
      lines.add('| $n | ${said.replaceAll('\n', ' ')} |');
      print('>> ${lines.last}');
    }
    Directory('build').createSync();
    File('build/hosts.md').writeAsStringSync('${lines.join('\n')}\n');
    expect(bad, lessThan(asks.length / 3));
  }, timeout: const Timeout(Duration(minutes: 20)));
}
