import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/area.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/leave.dart';
import '../core/location.dart';
import '../core/net/line.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/words.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../map/yf_map.dart';
import 'download.dart';
import 'offline_words.dart';
import 'regions.dart';
import 'sizes.dart';

/// What somebody wants to save: a shape with a name. With [region] it is one that is there and gets other parts.
class SaveAsk {
  const SaveAsk({required this.shape, required this.name, this.region});

  /// JSON of `YfShape`.
  final String shape;
  final String name;
  final Region? region;
}

/// The parts that were chosen the last time.
const wantedParts = Setting<List<String>>('offline.parts', ['map', 'places', 'routes']);

/// Choose what goes in, with the size of each part before anything is loaded.
class SavePage extends ConsumerStatefulWidget {
  const SavePage({super.key, required this.ask});
  final SaveAsk ask;
  @override
  ConsumerState<SavePage> createState() => _SavePageState();
}

class _SavePageState extends ConsumerState<SavePage> with OnMap, Once {
  late final _name = TextEditingController(text: widget.ask.name);
  late final YfShape _shape = YfShape.fromJson(text: widget.ask.shape);
  late final Set<Part> _parts = widget.ask.region != null
      ? {...widget.ask.region!.parts.keys}
      : {Part.map, for (final n in ref.read(settingsProvider.notifier).get(wantedParts)) ?Part.values.asNameMap()[n]};
  Map<Part, PartSize> _sizes = const {};
  bool _counting = true, _far = false;
  double _km2 = 0;
  AppFailure? _failure;
  int _turn = 0;

  int get _deepest => _far ? 11 : 15;

  @override
  void initState() {
    super.initState();
    unawaited(_count());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['area'];

  @override
  void drawOnMap() {
    final rings = _shape.rings();
    hands.shape('area', rings, filled: 0.14, edge: 3);
    final b = _shape.bounds();
    if (b != null) hands.fit([(b.west, b.south), (b.east, b.north)]);
  }

  Future<void> _count() async {
    final turn = ++_turn;
    setState(() {
      _counting = true;
      _failure = null;
      _sizes = const {};
    });
    try {
      _km2 = await _shape.km2();
      final l = await ref
          .read(sizesProvider)
          .all(
            _shape,
            _deepest,
            tell: (s) {
              if (mounted && turn == _turn) setState(() => _sizes = {...s});
            },
          );
      if (!mounted || turn != _turn) return;
      setState(() {
        _sizes = {...l};
        _counting = false;
      });
    } on Object catch (e) {
      if (!mounted || turn != _turn) return;
      setState(() {
        _counting = false;
        _failure = AppFailure.of(e);
      });
    }
  }

  int get _all => _parts.fold(0, (a, p) => a + (_sizes[p]?.bytes ?? 0));
  bool get _about => _parts.any((p) => _sizes[p]?.about ?? false);

  Future<void> _save() => once(() async {
    final name = _name.text.trim(), old = widget.ask.region, home = ref.read(regionHomeProvider);
    ref.read(settingsProvider.notifier).put(wantedParts, [for (final p in _parts) p.name]);
    await ref
        .read(downloadsProvider.notifier)
        .start(
          Wish(
            id: old?.id ?? newRegionId(),
            name: name.isEmpty ? w('My area') : name,
            shape: widget.ask.shape,
            parts: {..._parts},
            root: old?.folder.parent ?? home,
            deepest: _deepest,
            languages: {Words.language, 'en'}.toList(),
          ),
        );
    if (!mounted) return;
    showYfToast(
      context,
      w('Saving {name}. You can go on using the map.', {'name': name.isEmpty ? w('My area') : name}),
    );
    context.go('/offline');
  });

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(amountsProvider), p = context.yf;
    final room = ref.watch(roomProvider).value, counted = ref.watch(lineProvider) == Line.counted;
    final full = room != null && _all > 0 && _all + 200000000 > room.free;
    final ready = _sizes.containsKey(Part.map) && !full;
    return MapPage(
      rest: SheetRest.full,
      head: PageTop(widget.ask.region == null ? w('Save an area') : w('What it holds')),
      bottom: YfPrimaryButton(
        icon: Ph.downloadSimple,
        label: widget.ask.region == null ? w('Save') : w('Save the change'),
        trailing: _sizes.isEmpty ? null : sizeSay(a, _all, about: _about),
        onTap: ready ? _save : null,
      ),
      children: [
        YfField(controller: _name, hint: w('A name for it'), icon: Ph.pencilSimple, onPage: true),
        if (_failure != null)
          CalmCard(
            _failure!.say,
            icon: Ph.cloudSlash,
            detail: w('The size of a map is read from the internet before it is saved.'),
            action: w('Try again'),
            onAction: _count,
          )
        else ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: 12,
            children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _sizes.isEmpty ? w('Counting') : sizeSay(a, _all, about: _about),
                    style: YfType.display.copyWith(color: p.ink),
                  ),
                ),
              ),
              if (_km2 > 0) Text(a.area(_km2 * 1e6), style: YfType.caption.copyWith(color: p.inkSoft)),
            ],
          ),
          if (full)
            CalmCard(
              w('There is not enough room on this device.'),
              icon: Ph.warningCircle,
              detail: w('{n} are free. Choose less, or draw a smaller area.', {'n': a.bytes(room.free)}),
            ),
          RowsCard([
            for (final part in shownParts)
              if (part == Part.map || _sizes.containsKey(part) || _counting || _parts.contains(part))
                PartRow(
                  part: part,
                  on: _parts.contains(part),
                  size: _sizes[part],
                  counting: _counting && !_sizes.containsKey(part),
                  onChanged: part == Part.map
                      ? null
                      : (on) => setState(() {
                          on ? _parts.add(part) : _parts.remove(part);
                          // Pictures belong to stories.
                          if (part == Part.photos && on) _parts.add(Part.stories);
                          if (part == Part.stories && !on) _parts.remove(Part.photos);
                        }),
                ),
          ]),
          if (_km2 > 20000)
            YfCard(
              child: YfSwitchRow(
                icon: Ph.mountains,
                title: w('Only large roads and towns'),
                detail: w('Much smaller, without houses and small streets.'),
                value: _far,
                onChanged: (v) {
                  _far = v;
                  unawaited(_count());
                },
              ),
            ),
          if (counted)
            YfCard(
              child: YfSwitchRow(
                icon: Ph.cellSignalFull,
                title: w('Use mobile data'),
                detail: w('Off: it waits for Wi-Fi.'),
                value: ref.watch(setting(useMobileData)),
                onChanged: (v) => ref.read(settingsProvider.notifier).put(useMobileData, v),
              ),
            ),
        ],
      ],
    );
  }
}

/// One part with its sign, its size and a switch.
class PartRow extends ConsumerWidget {
  const PartRow({super.key, required this.part, required this.on, this.size, this.counting = false, this.onChanged});
  final Part part;
  final bool on, counting;
  final PartSize? size;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(amountsProvider);
    final (title, detail, icon) = partSay(part);
    final s = size == null ? (counting ? w('Counting') : w('Not here')) : sizeSay(a, size!.bytes, about: size!.about);
    if (onChanged == null) {
      return YfRow(
        icon: icon,
        title: title,
        detail: detail,
        trailing: Text(s, style: YfType.numberSmall.copyWith(fontSize: 13, color: context.yf.inkSoft)),
      );
    }
    return YfSwitchRow(
      icon: icon,
      title: title,
      detail: '$s. $detail',
      value: on,
      onChanged: size == null && !on ? null : onChanged,
    );
  }
}

/// What the map shows now, as something to save.
String squareAsk((double, double, double, double) seen) =>
    YfShape.line(points: [(seen.$1, seen.$2), (seen.$3, seen.$2), (seen.$3, seen.$4), (seen.$1, seen.$4)]).toJson();

/// A place with a size of its own, as a circle: a city by how many people live there.
String circleAsk(Point at, double metres) => YfShape.circle(lon: at.$1, lat: at.$2, metres: metres).toJson();

/// Where you are, for the first suggestion.
final hereProvider = Provider<Point?>((ref) => ref.watch(meProvider.select((m) => m.at)));

/// The folder for new regions: the last one that was chosen, when it can be used now.
final regionHomeProvider = Provider((ref) {
  final own = ref.watch(setting(regionHome));
  if (own.isNotEmpty) {
    final d = Directory(own);
    if (d.existsSync()) return d;
  }
  return Folder.folder('regions');
});
const regionHome = Setting('offline.home', '');

/// "Save this area" from the map's own menu: what is seen now.
class SaveSeenPage extends ConsumerStatefulWidget {
  const SaveSeenPage({super.key});
  @override
  ConsumerState<SaveSeenPage> createState() => _SaveSeenPageState();
}

class _SaveSeenPageState extends ConsumerState<SaveSeenPage> {
  late final _ask = SaveAsk(shape: squareAsk(ref.read(mapProvider).seen), name: '');
  @override
  Widget build(BuildContext context) => SavePage(ask: _ask);
}
