import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/area.dart';
import '../core/bridge/api/codes.dart';
import '../core/bridge/api/search.dart';
import '../core/bridge/api/stop.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/net/line.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import 'area_online.dart';
import 'auto.dart';
import 'download.dart';
import 'far.dart';
import 'offline_words.dart';
import 'online.dart';
import 'regions.dart';
import 'save_page.dart';
import 'sizes.dart';
import 'update.dart';

/// "Offline maps": what is saved, what is on its way, and all ways to save more.
class OfflinePage extends ConsumerStatefulWidget {
  const OfflinePage({super.key});
  @override
  ConsumerState<OfflinePage> createState() => _OfflinePageState();
}

class _OfflinePageState extends ConsumerState<OfflinePage> with OnMap {
  @override
  List<String> get overlays => const ['area'];

  /// All saved areas on the map, so it is seen where there is none.
  @override
  void drawOnMap() {
    final rings = <List<Point>>[];
    for (final r in ref.read(regionsProvider)) {
      try {
        rings.addAll(YfShape.fromJson(text: r.shape).rings());
      } on Object {
        continue; // a region without a shape
      }
    }
    rings.isEmpty ? hands.wipe(overlays) : hands.shape('area', rings, filled: 0.08, edge: 2);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider);
    final regions = ref.watch(regionsProvider), loads = ref.watch(downloadsProvider);
    ref.listen(regionsProvider, (_, _) => redraw());
    final near = ref.watch(nearAreasProvider), room = ref.watch(roomProvider).value;
    final settings = ref.read(settingsProvider.notifier);
    final fresh = [
      for (final l in loads)
        if (!l.wish.auto && !regions.any((r) => r.id == l.wish.id)) l,
    ];
    final own = regions.where((r) => !r.auto).toList(), auto = regions.where((r) => r.auto).toList();
    return MapPage(
      rest: SheetRest.full,
      head: PageTop(w('Offline maps')),
      children: [
        Text(w('Any place, any size.'), style: YfType.display.copyWith(color: p.ink)),
        LayoutBuilder(
          builder: (context, box) {
            final draw = YfPrimaryButton(
              icon: Ph.scribble,
              label: w('Draw an area'),
              onTap: () => context.push('/offline/draw'),
            );
            final trip = YfQuietButton(
              icon: Ph.path,
              label: w('Along a trip'),
              onPage: true,
              onTap: () => context.push('/offline/trip'),
            );
            return box.maxWidth / MediaQuery.textScalerOf(context).scale(1) < 320
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [draw, trip])
                : Row(
                    spacing: 8,
                    children: [
                      Expanded(flex: 11, child: draw),
                      Expanded(flex: 9, child: trip),
                    ],
                  );
          },
        ),
        if (own.isNotEmpty || fresh.isNotEmpty)
          RowsCard([
            for (final l in fresh) LoadingRow(l),
            for (final r in own) RegionRow(r, loading: loads.where((l) => l.wish.id == r.id).firstOrNull),
            if (room != null && regions.isNotEmpty) _RoomBar(regions: regions, free: room.free, all: room.all),
          ])
        else
          CalmCard(
            w('Nothing is saved yet.'),
            icon: Ph.mapTrifold,
            detail: w(
              'Save where you live or where you are going. Then the map, search and ways work without internet.',
            ),
          ),
        const ChoosePlace(),
        YfSection(w('By itself')),
        RowsCard([
          YfSwitchRow(
            icon: Ph.crosshairSimple,
            title: w('Around you, when the map is slow'),
            detail: _autoSay(a, auto, loads),
            value: ref.watch(setting(autoArea)),
            onChanged: (v) => settings.put(autoArea, v),
          ),
          for (final r in auto) RegionRow(r, loading: loads.where((l) => l.wish.id == r.id).firstOrNull),
          YfSwitchRow(
            icon: Ph.arrowsClockwise,
            title: w('New maps at night, on Wi-Fi'),
            detail: w('Only the parts that changed are loaded.'),
            value: ref.watch(setting(updatesAlone)),
            onChanged: (v) => settings.put(updatesAlone, v),
          ),
          YfSwitchRow(
            icon: Ph.cellSignalFull,
            title: w('Use mobile data for maps'),
            value: ref.watch(setting(useMobileData)),
            onChanged: (v) => settings.put(useMobileData, v),
          ),
          YfRow(
            icon: Ph.suitcase,
            title: w('Before a trip'),
            detail: w('yfgo asks once, then keeps where you live and where you are going.'),
            onTap: () => context.push('/offline/before'),
          ),
        ]),
        YfSection(w('Only offline')),
        YfCard(
          child: YfSwitchRow(
            icon: Ph.cloudSlash,
            title: w('Only offline'),
            detail: w('yfgo makes no connection at all.'),
            value: ref.watch(setting(onlyOffline)),
            onChanged: (v) => settings.put(onlyOffline, v),
          ),
        ),
        RowsCard([
          YfRow(
            icon: Ph.devices,
            title: w('Get a map from a friend'),
            detail: w('Over the same Wi-Fi, without internet'),
            onTap: () => context.push('/offline/take'),
          ),
          YfRow(
            icon: Ph.folderOpen,
            title: w('Where maps are kept'),
            detail: w('On this device, a memory card or a disk'),
            onTap: () => context.push('/offline/folders'),
          ),
          if (near.isNotEmpty)
            YfRow(
              icon: Ph.cloudCheck,
              title: w('Seen online'),
              detail: w('{n} of places and streets near where you searched', {
                'n': a.bytes(near.fold<int>(0, (s, r) => s + r.size)),
              }),
              trailing: YfIconButton(
                icon: Ph.trash,
                label: w('Remove'),
                onTap: () => ref.read(areaOnlineProvider).clear(),
              ),
            ),
        ]),
        const _HowItComes(),
      ],
    );
  }

  String _autoSay(Amounts a, List<Region> auto, List<Loading> loads) {
    final l = loads.where((l) => l.wish.auto).firstOrNull;
    if (l != null) return loadingSay(a, l);
    if (auto.isNotEmpty) return a.bytes(auto.fold<int>(0, (s, r) => s + r.size));
    return w('About 25 km around where you are. Now the map comes quickly enough.');
  }
}

/// A saved region: its size and the date of its data.
class RegionRow extends ConsumerWidget {
  const RegionRow(this.region, {super.key, this.loading});
  final Region region;
  final Loading? loading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(amountsProvider), r = region;
    final l = loading;
    if (l != null) return LoadingRow(l, there: true);
    final old = Clock.unix - r.made > 100 * 86400;
    return YfRow(
      icon: Ph.mapTrifold,
      title: r.name.isEmpty ? w('My area') : r.name,
      detail: [
        a.bytes(r.size),
        w('data of {day}', {'day': a.day(r.made)}),
        if (old) w('old'),
      ].join(', '),
      onTap: () => context.push('/offline/region/${r.id}'),
    );
  }
}

/// A region on its way, with a bar, and one button that stops it or lets it go on.
class LoadingRow extends ConsumerWidget {
  const LoadingRow(this.loading, {super.key, this.there = false});
  final Loading loading;

  /// The region is there already and gets newer or larger.
  final bool there;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(amountsProvider), l = loading, d = ref.read(downloadsProvider.notifier), p = context.yf;
    final rests = l.stage == LoadStage.paused || l.stage == LoadStage.failed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        YfRow(
          icon: Ph.downloadSimple,
          title: l.wish.name.isEmpty ? w('My area') : l.wish.name,
          detail: loadingSay(a, l),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              YfIconButton(
                icon: rests ? Ph.play : Ph.pause,
                label: rests ? w('Go on') : w('Pause'),
                onTap: () => rests ? d.goOn(l.wish.id) : d.pause(l.wish.id),
              ),
              YfIconButton(
                icon: Ph.x,
                label: there ? w('Stop the update') : w('Cancel'),
                onTap: () => d.cancel(l.wish.id),
              ),
            ],
          ),
        ),
        if (l.stage == LoadStage.runs || l.stage == LoadStage.paused)
          Semantics(
            value: '${(l.share * 100).round()}%',
            child: Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: l.all <= 0 ? null : l.share,
                  minHeight: 6,
                  color: p.accent,
                  backgroundColor: p.raised,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// What the maps take of the disk, each region a piece of the bar.
class _RoomBar extends ConsumerWidget {
  const _RoomBar({required this.regions, required this.free, required this.all});
  final List<Region> regions;
  final int free, all;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, a = ref.watch(amountsProvider);
    final used = regions.fold<int>(0, (s, r) => s + r.size);
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          ExcludeSemantics(
            child: LayoutBuilder(
              builder: (context, box) => ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: ColoredBox(
                  color: p.raised,
                  child: SizedBox(
                    height: 8,
                    child: Row(
                      spacing: 2,
                      children: [
                        for (final (i, r) in regions.take(8).indexed)
                          // At least a sign of it: beside a disk of 128 GB a city is nothing.
                          Container(
                            width: math.max(6, box.maxWidth * 0.8 * r.size / math.max(1, used + free)),
                            color: Color.alphaBlend(p.accent.withValues(alpha: i.isEven ? 1 : 0.6), p.raised),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Text(
            w('{used} used, {free} free', {'used': a.bytes(used), 'free': a.bytes(free)}),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
        ],
      ),
    );
  }
}

/// A country, a state or a city by its name.
class ChoosePlace extends ConsumerStatefulWidget {
  const ChoosePlace({super.key});
  @override
  ConsumerState<ChoosePlace> createState() => _ChoosePlaceState();
}

/// Something with a border or a size: what the list offers.
class _Offer {
  const _Offer(this.name, this.detail, this.shape, {this.code});
  final String name, detail;

  /// JSON of the shape. Empty for a country, whose border is read when it is chosen.
  final String shape;
  final String? code;
}

class _ChoosePlaceState extends ConsumerState<ChoosePlace> {
  List<_Offer>? _list;
  String _words = '';
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_find());
  }

  /// A city reaches further the more people live in it.
  static double _reach(YfPlace p) {
    final people = double.tryParse(p.more.where((m) => m.$1 == 'population').firstOrNull?.$2 ?? '') ?? 0;
    return switch (p.kind) {
      'city' => (math.sqrt(people) * 9).clamp(8000, 40000).toDouble(),
      _ => (math.sqrt(people) * 12).clamp(3500, 12000).toDouble(),
    };
  }

  Future<void> _find() async {
    final turn = ++_turn, words = _words.trim().toLowerCase();
    final out = <_Offer>[];
    try {
      final lands = await ref.read(landsProvider.future);
      final countries = await lands.list(language: Words.language);
      if (!mounted) return;
      final here = ref.read(hereProvider);
      final index = (await ref.read(engineProvider.future)).index;
      _Offer city(YfPlace p) =>
          _Offer(p.name, p.area.isEmpty ? w('City') : p.area, circleAsk((p.lon, p.lat), _reach(p)));
      if (words.isEmpty) {
        // Where you are: the city, the state, the country, and what is around it.
        final z = here == null ? null : yfZone(lon: here.$1, lat: here.$2, when: Clock.unix);
        if (here != null && index != null) {
          final l = await index.near(
            lon: here.$1,
            lat: here.$2,
            only: const YfFilter(flags: [], open: false, kinds: ['city', 'town']),
            within: 120000,
            most: 3,
            when: 0,
          );
          out.addAll([for (final n in l) city(n.place)]);
        }
        if (z != null && z.country.isNotEmpty) {
          final states = await lands.list(language: Words.language, country: z.country);
          out.addAll([
            for (final s in states)
              if (s.code == z.state) _Offer(s.name, w('State'), '', code: s.code),
            for (final c in countries)
              if (c.code == z.country) _Offer(c.name, w('Country'), '', code: c.code),
          ]);
          out.addAll([
            for (final s in (states..sort((a, b) => b.km2.compareTo(a.km2))).where((s) => s.code != z.state).take(3))
              _Offer(s.name, w('State'), '', code: s.code),
          ]);
        } else {
          final l = [...countries]..sort((a, b) => b.km2.compareTo(a.km2));
          out.addAll([for (final c in l.take(6)) _Offer(c.name, w('Country'), '', code: c.code)]);
        }
      } else {
        int fits(String name) {
          final n = name.toLowerCase();
          return n == words
              ? 0
              : n.startsWith(words)
              ? 1
              : n.split(RegExp(r'[ -]')).any((x) => x.startsWith(words))
              ? 2
              : 9;
        }

        final names = {for (final c in countries) c.code: c.name};
        final hits = <(int, _Offer)>[
          for (final l in await lands.find(words: words, language: Words.language, most: 8))
            l.code.length == 2
                ? (fits(l.name) * 3, _Offer(l.name, w('Country'), '', code: l.code))
                : (
                    fits(l.name) * 3 + 1,
                    _Offer(
                      l.name,
                      w('State, {country}', {'country': names[l.code.split('-').first] ?? ''}),
                      '',
                      code: l.code,
                    ),
                  ),
        ];
        if (index != null) {
          final a = await index.find(
            ask: YfAsk(
              words: words,
              me: here,
              view: const YfBounds(west: -180, south: -85, east: 180, north: 85),
              when: Clock.unix,
              language: Words.language,
              yours: const [],
              only: const YfFilter(flags: [], open: false, kinds: ['city', 'town', 'village', 'suburb']),
              without: const [],
              pages: const [],
              limit: 200,
              most: 8,
            ),
            stop: YfStop(),
          );
          for (final h in [?a.lead, ...a.near, ...a.far].take(8)) {
            hits.add((fits(h.place.name) * 3 + (h.place.kind == 'city' ? 1 : 2), city(h.place)));
          }
        }
        hits.sort((a, b) => a.$1.compareTo(b.$1));
        out.addAll([for (final h in hits.take(14)) h.$2]);
      }
    } on Object catch (e) {
      if (mounted && turn == _turn) setState(() => _list = out);
      AppFailure.of(e);
      return;
    }
    // The same city stands in the map more than once: as a city and as its middle.
    final had = <String>{};
    out.retainWhere((o) => had.add('${o.name}|${o.code ?? o.detail}'));
    if (mounted && turn == _turn) setState(() => _list = out);
  }

  Future<void> _open(_Offer o) async {
    var shape = o.shape;
    if (shape.isEmpty) {
      final s = await (await ref.read(landsProvider.future)).shape(code: o.code!);
      if (s == null || !mounted) return;
      shape = s.toJson();
    }
    if (mounted)
      await context.push(
        '/offline/save',
        extra: SaveAsk(shape: shape, name: o.name),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l = _list;
    ref.listen(hereProvider, (a, b) => a == null && b != null && _words.isEmpty ? _find() : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: YfSpace.blocks,
      children: [
        YfSection(w('Choose a place')),
        YfField(
          hint: w('Country, state or city'),
          icon: Ph.magnifyingGlass,
          onPage: true,
          onChanged: (v) {
            _words = v;
            unawaited(_find());
          },
        ),
        if (l == null)
          const RowsComing()
        else if (l.isEmpty)
          CalmCard(
            w('No country, state or city with this name is known here.'),
            icon: Ph.magnifyingGlass,
            detail: w('Draw it on the map instead.'),
            action: w('Draw an area'),
            onAction: () => context.push('/offline/draw'),
          )
        else
          RowsCard([
            for (final o in l)
              YfRow(
                icon: Ph.downloadSimple,
                title: o.name,
                detail: o.detail,
                trailing: _Size(o.code, o.shape),
                onTap: () => _open(o),
              ),
          ]),
      ],
    );
  }
}

/// The size of the map of an offer, when it can be read.
class _Size extends ConsumerWidget {
  const _Size(this.code, this.shape);
  final String? code;
  final String shape;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(code != null ? landSizeProvider(code!) : _shapeSize(shape));
    final a = ref.watch(amountsProvider);
    return n.when(
      data: (b) => b <= 0
          ? const SizedBox.shrink()
          : Text(a.bytes(b), style: YfType.numberSmall.copyWith(fontSize: 14, color: context.yf.ink)),
      loading: () => const SizedBox(width: 44),
      error: (_, _) => Icon(Ph.caretRight, size: 16, color: context.yf.inkFaint),
    );
  }
}

final _shapeSize = FutureProvider.autoDispose.family<int, String>((ref, shape) {
  ref.keepAlive();
  ref.watch(worldListProvider);
  return ref.watch(sizesProvider).map(YfShape.fromJson(text: shape), 15);
});

/// For the curious, and for a report: which source the map comes from, and how quickly.
class _HowItComes extends ConsumerWidget {
  const _HowItComes();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final o = ref.watch(onlinePiecesProvider);
    final l = [
      for (final s in o.order)
        if (o.pace[s]!.median case final m?) '${s.name} ${w('{n} ms', {'n': '$m'})}',
    ];
    if (l.isEmpty) return const SizedBox.shrink();
    return Text(
      w('Online the map comes from {list}.', {'list': l.join(', ')}),
      style: YfType.caption.copyWith(color: context.yf.inkFaint),
    );
  }
}
