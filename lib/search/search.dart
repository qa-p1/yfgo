import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/bridge/api/codes.dart' show YfBounds;
import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/bridge/api/stop.dart' show YfStop;
import '../core/clock.dart';
import '../core/point.dart';
import '../core/net/client.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/yf_map.dart';
import '../world/regions.dart';
import 'finder.dart';
import 'online.dart';

/// What is looked for on a way. [line] is what is left of it.
class AlongAsk {
  const AlongAsk({required this.line, required this.to, this.by = YfBy.car, this.kind = 'fuel', this.pick = false});
  final List<Point> line;
  final Point to;
  final YfBy by;

  /// Of `assets/kinds.json`.
  final String kind;

  /// The place comes back instead of opening: it becomes a stop.
  final bool pick;
}

/// The door into search. Other folders use only this file of `search/`.
abstract final class Search {
  /// Opens search, with words in the field when there are some.
  static Future<void> ask(BuildContext context, [String words = '']) =>
      context.push('/search${words.isEmpty ? '' : '?q=${Uri.encodeQueryComponent(words)}'}');

  /// Shows all of a kind (`cafe`, see `assets/kinds.json`) that are near, on the map and as a list.
  static Future<void> near(BuildContext context, String kind) => context.push('/near/$kind');

  /// The same around a place.
  static Future<void> nearSpot(BuildContext context, String kind, Spot at) => context.push('/near/$kind', extra: at);

  /// Places on a way, sorted by the minutes that they really add. With `pick` the chosen one comes back.
  static Future<Spot?> along(BuildContext context, AlongAsk ask) => context.push<Spot>('/along', extra: ask);

  /// The best places for some words, without a page: for the screen of a car.
  static Future<List<Spot>> find(ProviderContainer box, String words, {int most = 6}) async {
    final f = Finder(box, pick: true);
    try {
      await f.type(words, entered: true);
      final a = f.answer, seen = <String>{};
      return [
        if (a?.target case final t?) Spot(at: t, name: words),
        for (final h in [?a?.lead, ...?a?.near, ...?a?.far]) Spot.of(h.place),
        ...f.online,
      ].where((s) => seen.add('${s.id ?? s.at}')).take(most).toList();
    } finally {
      f.dispose();
    }
  }

  /// The place for an address out of a list, the best one first, and whether it is surely meant. Asks the internet, one address
  /// after the other and slowly, only when this device does not know it.
  static Future<({List<Spot> spots, bool sure})> address(ProviderContainer box, String words) async {
    final f = Finder(box, pick: true);
    try {
      await f.type(words, entered: true);
      final a = f.answer, seen = <String>{};
      if (a?.target case final t?) return (spots: [Spot(at: t, name: words)], sure: true);
      final hits = [
        for (final h in [?a?.lead, ...?a?.near, ...?a?.far]) (Spot.of(h.place), h.why.words),
      ];
      final all = [for (final h in hits.take(5)) h.$1], known = hits.isNotEmpty && hits.first.$2 >= 0.75;
      final sure = known && spellsOf(all.first, words) >= 0.6;
      final s = box.read(settingsProvider.notifier);
      if (!sure && s.get(searchOnline) && !s.get(onlyOffline)) {
        final o = OnlineSearch(box.read(clientProvider));
        final near = f.from ?? box.read(mapProvider).middle;
        final l = await o.photon(words, near, Words.language, Completer<void>().future);
        l.sort((x, y) => spellsOf(y, words).compareTo(spellsOf(x, words)));
        if (l.isNotEmpty && spellsOf(l.first, words) >= 0.5) return (spots: [...l.take(4), ...all.take(3)], sure: true);
        all.addAll(l.take(3));
      }
      return (spots: all.where((s) => seen.add('${s.id ?? s.at}')).toList(), sure: sure);
    } finally {
      f.dispose();
    }
  }

  /// The place with this name close to a point, or null. For names out of other apps that say only about where they are.
  static Future<Spot?> named(ProviderContainer box, String name, Point near, {double within = 5000}) async {
    Spot? best(Iterable<Spot> l) {
      final fits = [
        for (final s in l)
          if (metresBetween(s.at, near) <= within && spellsOf(s, name) >= 0.6) s,
      ]..sort((a, b) => metresBetween(a.at, near).compareTo(metresBetween(b.at, near)));
      return fits.firstOrNull;
    }

    final e = await box.read(engineProvider.future);
    if (e.covers(near) && e.index != null) {
      const off = 0.05;
      final a = await e.index!.find(
        ask: YfAsk(
          words: name,
          me: near,
          view: YfBounds(west: near.$1 - off, south: near.$2 - off, east: near.$1 + off, north: near.$2 + off),
          when: Clock.unix,
          language: Words.language,
          yours: const [],
          only: const YfFilter(flags: [], open: false, kinds: []),
          without: const [],
          pages: const [],
          limit: 100,
          most: 12,
        ),
        stop: YfStop(),
      );
      final s = best([
        for (final h in [?a.lead, ...a.near]) Spot.of(h.place),
      ]);
      if (s != null) return s;
    }
    final s = box.read(settingsProvider.notifier);
    if (!s.get(searchOnline) || s.get(onlyOffline)) return null;
    return best(
      await OnlineSearch(box.read(clientProvider)).photon(name, near, Words.language, Completer<void>().future),
    );
  }

  /// How much of what was written stands in the place, from 0 to 1.
  static double spellsOf(Spot s, String words) {
    List<String> cut(String t) => t.toLowerCase().split(RegExp(r'[\s,.;/()]+')).where((x) => x.length > 1).toList();
    final has = cut('${s.name} ${s.names.values.join(' ')} ${s.street} ${s.area}').toSet(), want = cut(words);
    if (want.isEmpty) return 0;
    return want.where((x) => has.any((y) => y == x || (x.length > 4 && y.startsWith(x)))).length / want.length;
  }

  /// Lets the person choose a place, by name or on the map. Null when they went back.
  static Future<Spot?> pick(BuildContext context, {required String title}) =>
      context.push<Spot>('/pick?title=${Uri.encodeQueryComponent(title)}');
}
