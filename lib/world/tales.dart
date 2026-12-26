import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/running.dart';
import '../core/settings.dart';
import '../core/speak.dart';
import '../core/spot.dart';
import '../core/sure.dart';
import '../core/words/words.dart';
import 'area_online.dart';
import 'stories.dart';
import 'wiki.dart';

/// The kinds of places that have something to tell.
const taleKinds = [
  'sight', 'monument', 'fort', 'ruins', 'museum', 'gallery', 'theatre', 'artwork', 'fountain', 'temple', 'mosque', //
  'church',
  'gurdwara',
  'synagogue',
  'worship',
  'market',
  'library',
  'townhall',
  'park',
  'garden',
  'viewpoint',
  'cemetery',
  'university', 'restaurant', 'cafe', 'bakery', 'cinema', 'hotel', 'train', 'zoo', 'post_office', 'embassy',
];

/// Those that somebody walks to only to see them.
const seenKinds = [
  'sight', 'monument', 'fort', 'ruins', 'museum', 'gallery', 'theatre', 'artwork', 'fountain', 'temple', 'mosque', //
  'church',
  'gurdwara',
  'synagogue',
  'worship',
  'market',
  'library',
  'park',
  'garden',
  'viewpoint',
  'zoo',
  'lake',
  'waterfall',
];

/// A place with what is told of it.
class Tale {
  const Tale(this.spot, this.text, {this.from = ''});
  final Spot spot;
  final String text;

  /// `Wikipedia`, or empty when only the map knows something.
  final String from;
}

/// What the map itself knows of a place, in one or two sentences. Empty when it is nothing worth a stop.
String factsOf(YfPlace p, String name) {
  final f = {for (final (k, v) in p.more) k: v};
  final built = RegExp(r'\b\d{3,4}\b').firstMatch(f['start_date'] ?? '')?[0];
  final by = f['architect'] ?? f['artist_name'];
  final said = [
    if (built != null && by != null)
      w('It is from {year}, by {name}.', {'year': built, 'name': by})
    else if (built != null)
      w('It is from {year}.', {'year': built})
    else if (by != null)
      w('It was made by {name}.', {'name': by}),
    if (f['inscription'] case final i? when i.length < 240) i,
    if (f['description'] case final d? when d.length < 300) d,
  ];
  return said.isEmpty ? '' : '$name. ${said.join(' ')}';
}

/// A place that may have a story: from the index, or from the articles of Wikipedia around here.
class TalePlace {
  const TalePlace(this.spot, {this.language = '', this.article = ''});
  final Spot spot;
  final String language, article;
  String get wikidata => spot.about?.wikidata ?? '';
  String get key => wikidata.isNotEmpty ? wikidata : (article.isNotEmpty ? article : spot.name);
}

final taleBookProvider = Provider<TaleBook>(TaleBook.new);

/// Finds places with a story, and the story: from the saved region, then Wikipedia, then the facts of the map.
class TaleBook {
  TaleBook(this.ref);
  final Ref ref;
  final Map<String, Future<Tale?>> _asked = {};
  final Map<String, Future<List<TalePlace>>> _articles = {};

  /// Around a point, the best known first. Articles come after what the index knows.
  Future<List<TalePlace>> around(Point at, {double within = 1200, int most = 60}) async {
    final index = await ref.read(areaOnlineProvider).index(at, whole: false);
    final l = index == null ? const <YfPlace>[] : await knownPlaces(index, at, within: within, most: most, worth: true);
    final out = [for (final p in l) TalePlace(Spot.of(p))];
    // A place with an article is mostly in both.
    final names = {
      for (final t in out) ...[t.spot.name, ...t.spot.names.values],
    };
    final more = [
      for (final t in await _near(at))
        if (metresBetween(at, t.spot.at) <= within && !names.contains(t.article)) t,
    ]..sort((a, b) => metresBetween(at, a.spot.at).compareTo(metresBetween(at, b.spot.at)));
    return [...out, ...more].take(most).toList();
  }

  Future<List<TalePlace>> _near(Point at) {
    final l = Words.language, key = '$l ${(at.$1 * 100).round()} ${(at.$2 * 100).round()}';
    return _articles[key] ??= () async {
      try {
        final wiki = Wiki(ref.read(clientProvider));
        final own = await wiki.articles(l, at);
        final all = [for (final x in own) (l, x.$1, x.$2)];
        if (l != 'en' && all.length < 8)
          all.addAll([for (final x in await wiki.articles('en', at)) ('en', x.$1, x.$2)]);
        return [
          for (final (l, title, p) in all)
            TalePlace(
              Spot(at: p, name: title.replaceAll(RegExp(r' \(.*\)$'), ''), kind: 'sight', source: 'wikipedia'),
              language: l,
              article: title,
            ),
        ];
      } on Object catch (e) {
        Log.say('tales', '${e.runtimeType}');
        unawaited(Future(() => _articles.remove(key))); // the internet may be there the next time
        return const <TalePlace>[];
      }
    }();
  }

  Future<Tale?> of(TalePlace t) => _asked[t.key] ??= _ask(t).then((x) {
    if (x == null) _asked.remove(t.key);
    return x;
  });

  Future<Tale?> _ask(TalePlace t) async {
    final l = Words.language, q = t.wikidata, client = ref.read(clientProvider);
    if (q.isNotEmpty) {
      final kept = (await ref.sure(storiesProvider.future)).of(q, l);
      if (kept != null) return Tale(t.spot, Story.fromJson(kept).short, from: 'Wikipedia');
    }
    try {
      if (t.article.isNotEmpty) {
        final s = await Wiki(client).summary(t.language, t.article);
        if (s != null) return Tale(t.spot, s.short, from: 'Wikipedia');
      } else if (q.isNotEmpty) {
        final j = await storyOf(client, q, {l, 'en'}, photos: false);
        final s = (j?[l] ?? j?['en']) as Map?;
        if (s != null) return Tale(t.spot, Story.fromJson(s.cast()).short, from: 'Wikipedia');
      }
    } on Object catch (e) {
      Log.say('tales', '${e.runtimeType}');
    }
    final about = t.spot.about, facts = about == null ? '' : factsOf(about, t.spot.title);
    return facts.isEmpty ? null : Tale(t.spot, facts);
  }
}

/// Places that people want to see around a point, the best known first. With [worth] only those of which something can be told.
Future<List<YfPlace>> knownPlaces(
  YfIndex index,
  Point at, {
  double within = 1200,
  int most = 60,
  bool worth = false,
}) async {
  final l = await index.near(
    lon: at.$1,
    lat: at.$2,
    only: YfFilter(flags: const [], open: false, kinds: worth ? taleKinds : seenKinds),
    within: within,
    most: within < 200 ? 24 : 600,
    when: Clock.unix,
  );
  bool good(YfPlace p) =>
      p.name.isNotEmpty &&
      (!worth ||
          p.wikidata.isNotEmpty ||
          p.more.any((x) => const {'start_date', 'inscription', 'architect'}.contains(x.$1)));
  final seen = <String>{};
  return ([
    for (final n in l)
      if (good(n.place) && seen.add(n.place.wikidata.isEmpty ? n.place.name : n.place.wikidata)) n.place,
  ]..sort((a, b) => b.known.compareTo(a.known))).take(most).toList();
}

class TalesView {
  const TalesView({this.on = false, this.facing = false, this.now, this.told = const []});

  /// Stories while walking, and the names of what one faces.
  final bool on, facing;
  final Tale? now;

  /// Told on this walk, the newest first.
  final List<Tale> told;
  TalesView copy({bool? on, bool? facing, Tale? now, List<Tale>? told}) =>
      TalesView(on: on ?? this.on, facing: facing ?? this.facing, now: now ?? this.now, told: told ?? this.told);
}

/// Told places with the day, so that nothing is told twice within a month.
const _toldSetting = Setting<Map<String, Object?>>('tales.told', {});

final talesProvider = NotifierProvider<Tales, TalesView>(Tales.new);

/// Tells stories of what is passed within 60 m, once each, and only when guidance has nothing to say. It goes on with the screen
/// off. With [TalesView.facing] it also names what is in front when the person turns.
class Tales extends Notifier<TalesView> {
  Point? _looked;
  bool _busy = false;
  int _quiet = 0;
  double _named = -1, _held = -1;
  Timer? _still;

  @override
  TalesView build() {
    ref.listen(meProvider, (old, m) {
      final h = m.here;
      if (h != null && state.on && h.at != old?.here?.at) _pass(h);
      if (state.facing && m.at != null) _turn(m);
    });
    ref.onDispose(() => _still?.cancel());
    return const TalesView();
  }

  void _need() {
    final me = ref.read(meProvider.notifier);
    if (!state.on && !state.facing) {
      me.done(this);
      Running.off(this);
      return;
    }
    me.need(this, Need.guide);
    Running.on(this, title: w('Walking guide'), text: w('Stories of what you pass'));
  }

  void tell(bool on) {
    _looked = null;
    _quiet = 0;
    state = TalesView(on: on, facing: state.facing, told: on ? state.told : const []);
    if (!on) Speak.stop();
    _need();
    final h = ref.read(meProvider).here;
    if (on && h != null) _pass(h);
  }

  void face(bool on) {
    _named = _held = -1;
    _still?.cancel();
    state = state.copy(facing: on);
    _need();
    if (on) _turn(ref.read(meProvider));
  }

  /// A story because the person asked for it.
  Future<void> hear(Tale t) async {
    state = state.copy(now: t);
    _quiet = Clock.unix + (t.text.length / 14).round();
    await Speak.tell(t.text);
  }

  Future<void> _pass(Here h) async {
    if (_busy || h.off > 60 || Clock.unix < _quiet || Speak.room() < 9) return;
    if (_looked != null && metresBetween(_looked!, h.at) < 8) return;
    _looked = h.at;
    _busy = true;
    try {
      final book = ref.read(taleBookProvider);
      final s = ref.read(settingsProvider.notifier), old = Clock.unix ~/ 86400 - 30;
      final told = {
        for (final e in s.get(_toldSetting).entries)
          if ((e.value! as num) > old) e.key: e.value,
      };
      for (final p in await book.around(h.at, within: 60)) {
        final key = p.key;
        if (told.containsKey(key)) continue;
        final t = await book.of(p);
        if (t == null) continue;
        // While the answer came, a turn may have come near.
        if (!state.on || Speak.room() < 6) return;
        told[key] = Clock.unix ~/ 86400;
        s.put(_toldSetting, told);
        // Long enough for the whole of it, and a rest after.
        _quiet = Clock.unix + (t.text.length / 14).round() + 8;
        state = state.copy(now: t, told: [t, ...state.told]);
        await Speak.tell(t.text);
        return;
      }
    } on Object catch (e) {
      Log.warn('tales', e);
    } finally {
      _busy = false;
    }
  }

  // What is in front.

  double _bearing(Me m) => m.compass >= 0 ? m.compass : (m.here?.heading ?? -1);
  static double _angle(double a, double b) => (a - b + 540) % 360 - 180;

  /// Names what is in front once the person stands still in a new direction for a moment.
  void _turn(Me m) {
    final b = _bearing(m);
    if (b < 0) return;
    if (_held >= 0 && _angle(b, _held).abs() <= 14) return;
    _held = b;
    _still?.cancel();
    _still = Timer(const Duration(milliseconds: 700), _name);
  }

  Future<void> _name() async {
    final at = ref.read(meProvider).at, b = _held;
    if (!state.facing || at == null || _busy || Speak.room() < 5) return;
    if (_named >= 0 && _angle(b, _named).abs() < 30) return;
    _named = b;
    _busy = true;
    try {
      final index = await ref.read(areaOnlineProvider).best(at);
      if (index == null) return;
      final f = await inFront(index, at, b);
      if (f == null || !state.facing) return;
      final (spot, metres, off) = f;
      await Speak.tick?.call((off / 30).clamp(-1, 1).toDouble());
      await Speak.tell('${spot.title}, ${ref.read(amountsProvider).way(metres)}');
    } on Object catch (e) {
      Log.warn('tales', e);
    } finally {
      _busy = false;
    }
  }
}

/// What one looks at: the best known and nearest place within 25 degrees of the direction. With its metres and how far it is to
/// the side in degrees.
Future<(Spot, double, double)?> inFront(YfIndex index, Point at, double bearing, {double within = 140}) async {
  final l = await index.near(
    lon: at.$1,
    lat: at.$2,
    only: const YfFilter(flags: [], open: false, kinds: []),
    within: within,
    most: 80,
    when: Clock.unix,
  );
  (Spot, double, double)? best;
  var most = -1.0;
  for (final n in l) {
    final p = n.place;
    if (p.name.isEmpty || n.metres < 6 || const {'street', 'house', 'postcode', 'suburb', 'city'}.contains(p.kind)) {
      continue;
    }
    final off = (bearingTo(at, (p.lon, p.lat)) - bearing + 540) % 360 - 180;
    if (off.abs() > 25) continue;
    final s = p.known + 1.2 * math.exp(-n.metres / 60) + 0.4 * (1 - off.abs() / 25);
    if (s > most) {
      most = s;
      best = (Spot.of(p), n.metres, off);
    }
  }
  return best;
}
