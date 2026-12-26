import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/link/live.dart';
import '../core/link/same.dart';
import '../core/bridge/api/search.dart';
import '../core/entries.dart';
import '../core/hours.dart';
import '../core/leave.dart';
import '../core/location.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/spot.dart';
import '../core/ui/chip.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../directions/directions.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import '../map/taps.dart';
import '../map/ui/place_row.dart';
import '../place/place.dart';
import 'filters_sheet.dart';
import 'finder.dart';
import 'mic.dart';
import 'search_here.dart';
import 'why_sheet.dart';

/// One field for places, streets, house numbers, kinds, coordinates, links, your own lists, settings and tools.
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key, this.words = '', this.pick, this.listen = false});

  /// In the field at first.
  final String words;

  /// The title when a place is chosen for another page: "Where from?". Then a tap gives the place back.
  final String? pick;

  /// Opened with the microphone.
  final bool listen;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> with OnMap {
  late final TextEditingController _text = TextEditingController(text: widget.words);
  final FocusNode _focus = FocusNode();
  late final Finder _find;
  late final MapSheetController _sheet = MapSheetController()
    ..rest.value = widget.words.isEmpty ? SheetRest.full : SheetRest.half;
  bool get _picks => widget.pick != null;

  /// A chain that is open, by the number of its first place.
  final Map<int, List<YfNear>> _open = {};
  bool _far = false;

  @override
  void initState() {
    super.initState();
    _find = Finder(ProviderScope.containerOf(context, listen: false), pick: _picks)..addListener(_changed);
    unawaited(_find.bringAround().catchError((_) {})); // no connection: what is saved is searched
    if (widget.words.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _enter(widget.words));
    } else if (widget.listen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _speak());
    }
  }

  @override
  void dispose() {
    _find.dispose();
    _text.dispose();
    _focus.dispose();
    _sheet.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final l = _find.linked;
    if (l != null) {
      _find.linked = null;
      return _take(l);
    }
    setState(() {});
    redraw();
  }

  @override
  void drawOnMap() => showSpots(hands, [
    if (_open.length == 1 && _find.answer != null)
      for (final n in _open.values.single) Spot.of(n.place)
    else ...[for (final p in _find.places) Spot.of(p), ..._find.online],
  ]);

  @override
  bool onMapTap(MapTap tap) {
    if (!_picks) return false;
    _take(spotOf(tap) ?? Spot(at: tap.at));
    return true;
  }

  // What the hands do.

  void _type(String s) {
    // A link of somebody who shares where they are.
    if (s.trim().startsWith('yfgo://hunt') && hasPage(ref, '/hunt/play')) {
      _text.clear();
      unawaited(context.push('/hunt/play', extra: s));
      return;
    }
    final same = Same.read(s) != null;
    if (same || secretOf(s) != null) {
      _text.clear();
      _focus.unfocus();
      unawaited(context.push(same ? '/same' : '/live', extra: s));
      return;
    }
    _open.clear();
    _far = false;
    _find.here = false;
    unawaited(_find.type(s));
    setState(() {});
  }

  void _enter(String s) {
    if (_text.text != s) _text.text = s;
    _focus.unfocus();
    _open.clear();
    if (s.trim().isEmpty) return;
    _find.type(s, entered: true).then((_) {
      if (!mounted || _find.words != s) return;
      final found = _find.places;
      if (found.isEmpty) return;
      ref.read(recents).add(words: s.trim());
      _fit();
    }).ignore();
  }

  void _fit() {
    final spots = [for (final p in _find.places.take(12)) (p.lon, p.lat)];
    if (spots.isNotEmpty && onTop) hands.fit(spots, most: 16.5);
  }

  void _take(Spot s) {
    _focus.unfocus();
    if (_picks) return leave(context, s);
    ref.read(recents).add(spot: s);
    Place.open(context, s);
  }

  Future<void> _speak() async {
    _focus.unfocus();
    final s = await listenForWords(context);
    if (s != null && s.isNotEmpty && mounted) _enter(s);
  }

  Future<void> _chain(YfHit h) async {
    if (_open.remove(h.place.id) != null) {
      setState(() {});
      return redraw();
    }
    final l = await _find.branches(h);
    if (!mounted) return;
    setState(() => _open[h.place.id] = l);
    redraw();
    if (l.length > 1) unawaited(hands.fit([for (final n in l.take(8)) (n.place.lon, n.place.lat)], most: 16));
  }

  // What is seen.

  @override
  Widget build(BuildContext context) {
    final empty = _find.empty;
    return MapPage(
      controller: _sheet,
      onMap: _picks || empty ? null : SearchHere(finder: _find, onSearch: _open.clear),
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          if (_picks) PageTop(widget.pick!),
          Row(
            children: [
              if (!_picks) ...[
                Transform.translate(
                  offset: const Offset(-8, 0),
                  child: YfIconButton(
                    icon: Directionality.of(context) == TextDirection.rtl ? Ph.arrowRight : Ph.arrowLeft,
                    label: w('Back'),
                    onTap: () => leave(context),
                  ),
                ),
              ],
              Expanded(
                child: Semantics(
                  label: w('Search'),
                  child: YfField(
                    controller: _text,
                    focusNode: _focus,
                    autofocus: widget.words.isEmpty && !widget.listen,
                    onPage: true,
                    icon: Ph.magnifyingGlass,
                    hint: w('Place, street or question'),
                    keyboard: TextInputType.webSearch,
                    onChanged: _type,
                    onSubmitted: _enter,
                    trailing: _text.text.isEmpty
                        ? YfIconButton(icon: Ph.microphone, label: w('Speak'), onTap: _speak)
                        : YfIconButton(
                            icon: Ph.x,
                            label: w('Clear'),
                            onTap: () {
                              _text.clear();
                              _find.only = const YfFilter(flags: [], open: false, kinds: []);
                              _type('');
                              _focus.requestFocus();
                            },
                          ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      children: empty ? _before() : _found(),
    );
  }

  /// Before the first letter: yours, what was searched last, and what can be typed.
  List<Widget> _before() {
    final all = ref.watch(recentsProvider), me = ref.watch(meProvider.select((m) => m.at));
    final home = ref.watch(roleProvider('home')), work = ref.watch(roleProvider('work'));
    final shown = all.where((r) => !_picks || r.spot != null).take(12).toList();
    Widget row(Recent r) {
      final bin = YfIconButton(
        icon: r.pinned ? PhFill.pushPin : Ph.pushPin,
        iconColor: r.pinned ? context.yf.accentText : context.yf.inkSoft,
        label: r.pinned ? w('Unpin') : w('Pin'),
        onTap: () => ref.read(recents).pin(r, !r.pinned),
      );
      final all = ref.read(recents);
      void hold() =>
          showYfToast(context, w('Remove it from the list?'), action: w('Remove'), onAction: () => all.forget(r));
      return r.spot == null
          ? PlainRow(
              lead: const YfBadge(Ph.magnifyingGlass),
              title: PlainRow.titleText(context, r.words),
              under: PlainRow.underText(context, w('Search')),
              trailing: bin,
              onTap: () => _enter(r.words),
              onHold: hold,
            )
          : PlaceRow(
              r.spot!,
              title: ref.watch(yourPlaceProvider(r.spot!))?.title,
              metres: metresFrom(me, r.spot!.at),
              trailing: bin,
              onTap: () => _take(r.spot!),
              onHold: hold,
            );
    }

    final pinned = shown.where((r) => r.pinned).toList(), last = shown.where((r) => !r.pinned).toList();
    return [
      if (_picks)
        RowsCard([
          PlainRow(
            lead: const YfBadge(Ph.gpsFix),
            title: PlainRow.titleText(context, w('Where I am')),
            onTap: _whereIAm,
          ),
          if (home != null)
            PlaceRow(home.spot, title: w('Home'), metres: metresFrom(me, home.spot.at), onTap: () => _take(home.spot)),
          if (work != null)
            PlaceRow(work.spot, title: w('Work'), metres: metresFrom(me, work.spot.at), onTap: () => _take(work.spot)),
          PlainRow(
            lead: const YfBadge(Ph.mapTrifold),
            title: PlainRow.titleText(context, w('Choose on the map')),
            onTap: () async {
              _focus.unfocus();
              final s = await context.push<Spot>('/pick/map?title=${Uri.encodeQueryComponent(widget.pick!)}');
              if (s != null && mounted) _take(s);
            },
          ),
        ]),
      if (pinned.isNotEmpty) RowsCard([for (final r in pinned) row(r)]),
      if (last.isNotEmpty) ...[
        YfSection(
          w('Last time'),
          trailing: YfIconButton(icon: Ph.trash, label: w('Forget all searches'), onTap: () => _forgetAll()),
        ),
        RowsCard([for (final r in last) row(r)]),
      ],
      if (!_picks) ...[
        YfSection(w('Try')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in [
              w('coffee'),
              w('pharmacy open now'),
              w('cafes within 5 min walk of a metro'),
              w('toilets near me'),
              w('measure'),
            ])
              MapChip(label: s, onTap: () => _enter(s)),
            MapChip(icon: Ph.image, label: w('A picture'), onTap: () => context.push('/search/picture')),
            MapChip(icon: Ph.linkSimple, label: w('Paste a link'), onTap: () => context.push('/search/link')),
            MapChip(icon: Ph.scribble, label: w('Draw where'), onTap: () => context.push('/search/draw')),
            MapChip(icon: Ph.firstAidKit, label: w('Nearest help'), onTap: () => context.push('/nearest')),
          ],
        ),
      ],
    ];
  }

  void _forgetAll() {
    final all = ref.read(recents);
    showYfSheet<void>(
      context,
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 14,
        children: [
          Text(w('Forget all searches?'), style: YfType.heading.copyWith(color: context.yf.ink)),
          PlainRow.underText(context, w('What you pinned stays. The rest is gone from this device at once.')),
          Consumer(
            builder: (context, ref, _) => YfSwitchRow(
              icon: Ph.clockCounterClockwise,
              title: w('Remember searches'),
              detail: w('Only on this device'),
              value: ref.watch(setting(keepSearches)),
              onChanged: (v) => ref.read(settingsProvider.notifier).put(keepSearches, v),
            ),
          ),
          YfQuietButton(
            label: w('Forget all'),
            danger: true,
            onTap: () {
              all.forgetAll();
              leave(context);
            },
          ),
        ],
      ),
    );
  }

  Future<void> _whereIAm() async {
    var me = ref.read(meProvider);
    if (me.at == null) {
      await ref.read(meProvider.notifier).ask();
      if (!mounted) return;
      me = ref.read(meProvider);
    }
    if (!mounted) return;
    if (me.at == null) return showYfToast(context, w('This device does not know where it is.'));
    _take(Spot(at: me.at!, name: w('Where I am'), source: 'you'));
  }

  List<Widget> _found() {
    final f = _find, a = f.answer, amounts = ref.watch(amountsProvider);
    final entries = ref.watch(entriesProvider), typed = f.words.trim();
    final far = [...?a?.far], places = f.places;
    final asked = a?.understood.where((c) => c.what != 'point').toList() ?? const <YfChip>[];
    final point = a?.understood.where((c) => c.what == 'point').firstOrNull;
    final pages = [for (final p in a?.pages ?? const <String>[]) ?entries.elementAtOrNull(int.parse(p))]
        .take(3)
        .toList();
    final bare =
        a != null &&
        places.isEmpty &&
        a.lead == null &&
        far.isEmpty &&
        a.kinds.isEmpty &&
        pages.isEmpty &&
        f.online.isEmpty &&
        a.action.isEmpty &&
        a.link == null &&
        f.failure == null &&
        f.missing.isEmpty;
    final nothing = bare && !f.busy;
    final pagesFirst = pages.isNotEmpty && places.every((p) => p.name.toLowerCase() != typed.toLowerCase());
    final tools = [
      if (pages.isNotEmpty)
        RowsCard([
          for (final e in pages)
            PlainRow(
              lead: YfBadge(e.icon),
              title: PlainRow.titleText(context, w(e.title)),
              under: PlainRow.underText(context, switch (e.kind) {
                EntryKind.tool => w('Tool'),
                EntryKind.page => w('Page'),
                EntryKind.setting => w('Setting'),
              }),
              onTap: () => context.push(e.route),
            ),
        ]),
    ];
    return [
      if (f.failure != null) CalmCard(f.failure!.say, icon: Ph.info),
      if (a != null && a.action.isNotEmpty && !_picks) _Action(a.action),
      if (asked.isNotEmpty || f.filtered) _Understood(finder: f, chips: asked, count: places.length),
      if (f.missing.isNotEmpty) _missing(f.missing),
      if (f.withoutNumber)
        PlainRow.underText(context, w('This number is not in the map. Here is the street.'), lines: 3),
      if (a?.lead != null) RowsCard([_far1(a!.lead!, amounts)]),
      if ((a?.kinds.isNotEmpty ?? false) && !_picks)
        RowsCard([for (final k in a!.kinds.take(3)) _KindRow(kind: k, finder: f)]),
      if (pagesFirst) ...tools,
      if (point != null && places.isNotEmpty) RowsCard([_point(places.first, amounts)]),
      if (f.along != null) RowsCard([for (final h in f.along!) _alongRow(h.place, h.adds, h.metres, amounts)]),
      if (f.along != null && f.along!.isEmpty)
        CalmCard(w('Nothing like that on this way.'), icon: Ph.path, detail: w('Look at names near you instead.')),
      if (f.along == null && point == null && a != null && a.near.isNotEmpty)
        RowsCard([
          for (final h in a.near) ...[
            _hit(h, typed, amounts),
            for (final n in _open[h.place.id]?.skip(1) ?? const <YfNear>[])
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 14),
                child: PlaceRow(
                  Spot.of(n.place),
                  metres: _away(n.place, n.metres),
                  onTap: () => _take(Spot.of(n.place)),
                ),
              ),
          ],
        ]),
      if (places.length > 3 && !MapPage.atSide(MediaQuery.sizeOf(context)))
        YfQuietButton(
          icon: Ph.mapTrifold,
          label: w('Show all on the map'),
          onPage: true,
          onTap: () {
            _focus.unfocus();
            _sheet.go(SheetRest.low);
            _fit();
          },
        ),
      if (far.isNotEmpty)
        RowsCard([
          if (!_far)
            PlainRow(
              lead: const YfBadge(Ph.globe),
              title: PlainRow.titleText(context, w('Somewhere else')),
              under: PlainRow.underText(
                context,
                [
                  for (final h in far.take(2))
                    [Spot.of(h.place).title, h.place.area].where((s) => s.isNotEmpty).join(', '),
                ].join('. '),
              ),
              trailing: Icon(Ph.caretDown, size: 17, color: context.yf.inkFaint),
              onTap: () => setState(() => _far = true),
            )
          else
            for (final h in far) _far1(h, amounts),
        ]),
      if (!pagesFirst) ...tools,
      if (bare && (f.coming || f.busy)) ...[
        PlainRow.underText(
          context,
          f.looking
              ? w('Loading the places of that town. They come up as soon as they are there.')
              : w('Loading the places around here. They come up as soon as they are there.'),
          lines: 3,
        ),
        const RowsComing(rows: 3),
      ] else if (nothing && f.unreached && f.onlineState != 'asking')
        CalmCard(
          w('The places around here could not be loaded.'),
          icon: Ph.cloudSlash,
          detail: ref.watch(setting(onlyOffline))
              ? w('"Only offline" is on. This is what is saved on this device.')
              : w('Nothing is saved around here, and the internet does not answer.'),
          action: w('Try again'),
          onAction: () => f.bringAround().whenComplete(f.again).ignore(),
        )
      else if (nothing && f.onlineState != 'asking')
        ..._nothing(a),
      if (a == null && f.busy) const RowsComing(rows: 4),
      if (f.online.isNotEmpty) ...[
        YfSection(w('From the internet')),
        RowsCard([
          for (final s in f.online)
            PlaceRow(s, fits: typed, metres: metresFrom(f.from, s.at), said: s.area, onTap: () => _take(s)),
        ]),
      ],
      if (f.coming && a != null && !bare)
        PlainRow.underText(
          context,
          f.looking
              ? w('More places of that town are still loading.')
              : w('More places around here are still loading.'),
        ),
      if (f.onlineState == 'asking') const RowsComing(rows: 1),
      if (f.onlineState == 'offline')
        PlainRow.underText(context, w('"Only offline" is on. This is what is saved on this device.'), lines: 3),
      if (f.onlineState == 'failed' && !f.coming && !f.busy)
        PlainRow.underText(context, w('No answer from the internet now. This is what is on this device.'), lines: 3),
      if (a != null && !nothing && !f.busy)
        PlainRow.underText(context, w('Found in {n} ms, on this device.', {'n': f.took < 1 ? 1 : f.took})),
    ];
  }

  List<Widget> _nothing(YfAnswer a) => [
    CalmCard(
      w('Nothing with that name here.'),
      icon: Ph.magnifyingGlass,
      detail: a.understood.isNotEmpty || _find.filtered
          ? w('Take away one of the wishes above, or look in a wider area.')
          : w('Look at the spelling, or move the map to another place and search there.'),
    ),
    RowsCard([
      if (a.meant != null)
        PlainRow(
          lead: const YfBadge(Ph.textAa),
          title: PlainRow.titleText(context, w('Did you mean "{words}"?', {'words': a.meant!})),
          onTap: () => _enter(a.meant!),
        ),
      PlainRow(
        lead: const YfBadge(Ph.arrowsOut),
        title: PlainRow.titleText(context, w('Look in a wider area')),
        onTap: () async {
          await hands.zoomBy(-2.5);
          await _find.searchHere();
          _sheet.go(SheetRest.half);
        },
      ),
      if (!_picks)
        PlainRow(
          lead: const YfBadge(Ph.plus),
          title: PlainRow.titleText(context, w('Add this place to the map')),
          onTap: () => context.push('/fix/add?name=${Uri.encodeQueryComponent(_find.words.trim())}'),
        ),
    ]),
  ];

  Widget _missing(String what) => switch (what) {
    'me' => CalmCard(
      w('The way starts where you are, and this device does not know where that is.'),
      icon: Ph.gpsFix,
      action: w('Find me'),
      onAction: () async {
        await ref.read(meProvider.notifier).ask();
        await _find.again();
      },
    ),
    'home' || 'work' => CalmCard(
      what == 'home' ? w('Where is home?') : w('Where do you work?'),
      icon: what == 'home' ? Ph.house : Ph.briefcase,
      detail: w('It stays on this device.'),
      action: w('Choose the place'),
      onAction: () async {
        if (await setRole(context, ref, what)) await _find.again();
      },
    ),
    _ => CalmCard(w('"{place}" was not found, so the way there is not known.', {'place': what}), icon: Ph.path),
  };

  void _why(YfHit h) => showWhy(context, ref, h, _find.words);

  /// From the person, as on every other page. Somebody who looks at another country is told how far it is from what they see.
  double _away(YfPlace p, double metres) {
    final me = ref.read(meProvider).at;
    final d = me == null ? null : metresBetween(me, (p.lon, p.lat));
    return d == null || d > 100000 ? metres : d;
  }

  Widget _hit(YfHit h, String typed, dynamic amounts) {
    final s = Spot.of(h.place), a = ref.read(amountsProvider), open = _open.containsKey(h.place.id);
    final mine = ref.watch(yourPlaceProvider(s));
    final chain = h.more.isNotEmpty && !_picks;
    return PlaceRow(
      s,
      fits: typed,
      title: mine != null && mine.own.isNotEmpty ? mine.own : null,
      metres: _away(h.place, h.metres),
      more: chain ? w('{n} near you', {'n': h.more.length + 1}) : null,
      said: h.beside != null
          ? w('{way} from {place}', {'way': a.way(h.beside!.metres), 'place': h.beside!.name})
          : mine != null && mine.been
          ? w('You were here')
          : mine != null && mine.own.isNotEmpty
          ? s.names['alt']
          : null,
      trailing: chain ? Icon(open ? Ph.caretUp : Ph.caretDown, size: 17, color: context.yf.inkFaint) : null,
      onTap: chain && !open ? () => _chain(h) : () => _take(s),
      onHold: () => _why(h),
    );
  }

  Widget _alongRow(YfPlace p, double adds, double metres, dynamic amounts) => PlaceRow(
    Spot.of(p),
    metres: metres,
    trailing: Text(
      adds < 45 ? w('On the way') : w('+{time}', {'time': ref.read(amountsProvider).time(adds)}),
      style: YfType.numberSmall.copyWith(color: context.yf.ink),
    ),
    onTap: () => _take(Spot.of(p)),
  );

  Widget _far1(YfHit h, dynamic amounts) {
    final s = Spot.of(h.place), a = ref.read(amountsProvider);
    return PlainRow(
      lead: const YfBadge(Ph.globe),
      title: PlainRow.titleText(context, s.title),
      under: PlainRow.underText(
        context,
        [
          if (s.area.isNotEmpty) s.area,
          w('{way} away', {'way': a.way(h.metres)}),
        ].join(', '),
      ),
      onTap: () => _take(s),
      onHold: () => _why(h),
    );
  }

  Widget _point(YfPlace p, dynamic amounts) {
    final me = ref.read(meProvider).at, a = ref.read(amountsProvider);
    return PlainRow(
      lead: const YfBadge(Ph.mapPin),
      title: PlainRow.titleText(context, w('This point')),
      under: PlainRow.underText(context, [p.name, if (me != null) a.way(metresBetween(me, (p.lon, p.lat)))].join(', ')),
      onTap: () => _take(Spot(at: (p.lon, p.lat), source: 'link')),
    );
  }
}

/// Asks where home or work is and keeps it. Gives back whether it is known now.
Future<bool> setRole(BuildContext context, WidgetRef ref, String role) async {
  final yours = ref.read(yourPlaces);
  final s = await context.push<Spot>(
    '/pick?title=${Uri.encodeQueryComponent(role == 'home' ? w('Where is home?') : w('Where do you work?'))}',
  );
  if (s == null) return false;
  await yours.role(s, role);
  return true;
}

/// "home" goes home, "where did I park" shows the car.
class _Action extends ConsumerWidget {
  const _Action(this.what);
  final String what;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = what == 'parked' ? 'car' : what;
    final there = ref.watch(roleProvider(role)),
        me = ref.watch(meProvider.select((m) => m.at)),
        a = ref.watch(amountsProvider);
    final title = switch (role) {
      'home' => w('Go home'),
      'work' => w('Go to work'),
      _ => w('Your car'),
    };
    final icon = switch (role) {
      'home' => PhFill.house,
      'work' => PhFill.briefcase,
      _ => PhFill.car,
    };
    if (there == null && role == 'car') {
      return CalmCard(
        w('yfgo does not know where your car is.'),
        icon: Ph.car,
        detail: w('It remembers it when you end a drive, or when you save it by hand.'),
        action: me == null ? null : w('It is here'),
        onAction: () => ref.read(yourPlaces).role(Spot(at: me!, name: w('Your car'), source: 'you'), 'car'),
      );
    }
    return RowsCard([
      PlainRow(
        lead: YfBadge(icon),
        title: PlainRow.titleText(context, title),
        under: PlainRow.underText(
          context,
          there == null
              ? w('Say once where it is')
              : [there.spot.title, if (me != null) a.way(metresBetween(me, there.spot.at))].join(', '),
        ),
        onTap: () async {
          if (there != null)
            return role == 'car' ? Place.open(context, there.spot) : Directions.open(context, there.spot);
          await setRole(context, ref, role);
        },
      ),
    ]);
  }
}

/// A kind, with how many are near. Opens all of them on the map.
class _KindRow extends ConsumerWidget {
  const _KindRow({required this.kind, required this.finder});
  final YfKind kind;
  final Finder finder;
  @override
  Widget build(BuildContext context, WidgetRef ref) => PlainRow(
    lead: KindBadge(kind.id),
    title: PlainRow.titleText(context, Kinds.of(kind.id).title),
    under: FutureBuilder(
      future: finder.count(kind.id),
      builder: (context, n) => PlainRow.underText(context, switch (n.data) {
        null => w('All of them near you'),
        0 => w('None within {way}', {'way': ref.read(amountsProvider).way(1500)}),
        final int i => w('{n} within {way}', {'n': i >= 100 ? '100+' : i, 'way': ref.read(amountsProvider).way(1500)}),
      }),
    ),
    onTap: () {
      FocusManager.instance.primaryFocus?.unfocus();
      context.push('/near/${kind.id}');
    },
  );
}

/// What was understood of a sentence, as chips that go with a tap, and the filters.
class _Understood extends ConsumerWidget {
  const _Understood({required this.finder, required this.chips, required this.count});
  final Finder finder;
  final List<YfChip> chips;
  final int count;

  static String say(YfChip c, WidgetRef ref) {
    final a = ref.read(amountsProvider);
    return switch (c.what) {
      'open' => c.text == 'at' ? w('Open at {t}', {'t': a.hour(c.number.round())}) : w('Open now'),
      'near' => w('near {place}', {'place': c.text}),
      'in' => w('in {place}', {'place': c.text}),
      'along' => c.text == 'home' ? w('on the way home') : w('on the way to {place}', {'place': c.text}),
      'within' => switch (c.text) {
        'walk' => w('{n} min walk', {'n': c.number.round()}),
        'ride' => w('{n} min by bike', {'n': c.number.round()}),
        'drive' => w('{n} min drive', {'n': c.number.round()}),
        _ => w('within {way}', {'way': a.way(c.number)}),
      },
      'size' => w('larger than {area}', {'area': a.area(c.number)}),
      'flag' => flagTitle(c.text),
      _ => c.text,
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, more = finder.only.flags.length + (finder.only.open ? 1 : 0);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final c in chips)
          YfPress(
            onTap: () => finder.drop(c.id),
            radius: YfRadii.chip,
            color: p.accentSoft,
            label: w('Take away: {what}', {'what': say(c, ref)}),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: YfSize.minTap),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    Flexible(
                      child: ExcludeSemantics(
                        child: Text(say(c, ref), style: YfType.strong.copyWith(color: p.accentText, fontSize: 14)),
                      ),
                    ),
                    Icon(Ph.x, size: 14, color: p.accentText),
                  ],
                ),
              ),
            ),
          ),
        MapChip(
          icon: Ph.slidersHorizontal,
          label: more == 0 ? w('Filters') : w('Filters, {n}', {'n': more}),
          on: more > 0,
          onTap: () => showFilters(context, finder.only, (flags, open) => finder.filter(flags: flags, open: open)),
        ),
        if (count > 0) Text(w('{n} found', {'n': count}), style: YfType.caption.copyWith(color: p.inkSoft)),
      ],
    );
  }
}

/// For rows elsewhere: "Open until 18:30" of a place, or that nobody knows.
String openOrUnknown(YfPlace p, WidgetRef ref) =>
    OpenHours.say(p.hours, p.lon, p.lat, ref.read(amountsProvider))?.all ?? hoursUnknown;
