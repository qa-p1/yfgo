import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/db/db.dart' as db;
import '../core/errors.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/hands.dart';
import '../map/looks/look.dart';
import '../map/on_map.dart';
import '../map/taps.dart';
import '../map/ui/place_row.dart';
import '../world/files.dart';
import '../world/drawing.dart';
import 'web_file.dart';

/// Your places on a map for a website: one file that works by itself.
class WebPage extends ConsumerStatefulWidget {
  const WebPage({super.key, this.spot});
  final Spot? spot;
  @override
  ConsumerState<WebPage> createState() => _WebPageState();
}

class _WebPageState extends ConsumerState<WebPage> with OnMap {
  late final _title = TextEditingController(text: widget.spot?.title ?? w('How to find us'));
  late final _places = <(Spot, String)>[if (widget.spot case final s?) (s, s.note)];
  String _look = 'Calm';
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['pins', 'dots'];

  @override
  void drawOnMap() => showSpots(hands, [for (final (s, _) in _places) s]);

  @override
  bool onMapTap(MapTap tap) {
    final s = spotOf(tap) ?? Spot(at: tap.at, name: w('Place {n}', {'n': _places.length + 1}), source: 'you');
    setState(() => _places.add((s, '')));
    redraw();
    return true;
  }

  void _addAll(Iterable<YourPlace> l) {
    setState(() {
      for (final y in l) {
        if (!_places.any((p) => p.$1.same(y.spot))) {
          _places.add((Spot(at: y.spot.at, name: y.title, kind: y.spot.kind, id: y.spot.id), y.note));
        }
      }
    });
    redraw();
    if (_places.isNotEmpty) hands.fit([for (final (s, _) in _places) s.at], most: 16);
  }

  Future<void> _make() async {
    setState(() => _busy = true);
    try {
      final l = [for (final (s, _) in _places) s.at];
      final west = l.map((p) => p.$1).reduce(math.min), east = l.map((p) => p.$1).reduce(math.max);
      final south = l.map((p) => p.$2).reduce(math.min), north = l.map((p) => p.$2).reduce(math.max);
      final Point mid = ((west + east) / 2, (south + north) / 2);
      final across = metresBetween((west, mid.$2), (east, mid.$2)),
          up = metresBetween((mid.$1, south), (mid.$1, north));
      final metres = math.max(2400.0, math.max(across, up * 1.4) * 1.5);
      if (metres > 120000)
        throw AppFailure('far', w('These places are too far apart for one page. Take away the far ones.'));
      final d = await Drawing.bring(mid, metres, 1.4), look = Look.of(_look), title = _title.text.trim();
      final page = webFile(
        title: title,
        map: await webMap(d, look),
        high: d.high,
        look: look,
        places: [
          for (final (s, note) in _places)
            if (d.at(s.at) case final Offset o) WebPlace(s.title, note, o.dx, o.dy),
        ],
      );
      await shareFile('map.html', utf8.encode(page));
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, all = ref.watch(yourPlacesProvider), saved = all.where((y) => y.saved && y.role.isEmpty);
    final lists = ref.watch(db.rowsProvider(db.Table.lists)).value ?? const <db.Row>[];
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Map for a website')),
          Text(w('Tap the map to add places.'), style: YfType.body.copyWith(color: p.inkSoft)),
        ],
      ),
      bottom: YfPrimaryButton(
        label: w('Make the file'),
        icon: Ph.export,
        busy: _busy,
        onTap: _places.isEmpty || _busy ? null : _make,
      ),
      children: [
        YfField(controller: _title, hint: w('Title'), icon: Ph.textAa),
        if (saved.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              YfQuietButton(
                label: w('All that you saved'),
                icon: Ph.bookmarkSimple,
                onPage: true,
                onTap: () => _addAll(saved),
              ),
              for (final l in lists)
                if (all.any((y) => y.lists.contains(l.id)))
                  YfQuietButton(
                    label: '${l['name'] ?? ''}',
                    icon: Ph.listBullets,
                    onPage: true,
                    onTap: () => _addAll(all.where((y) => y.lists.contains(l.id))),
                  ),
            ],
          ),
        if (_places.isNotEmpty)
          RowsCard([
            for (final x in _places)
              PlaceRow(
                x.$1,
                trailing: YfIconButton(
                  icon: Ph.x,
                  label: w('Take it away'),
                  onTap: () {
                    setState(() => _places.remove(x));
                    redraw();
                  },
                ),
              ),
          ]),
        YfChips<String>(
          value: _look,
          choices: [
            for (final l in Look.all)
              if (!l.satellite) YfChoice(l.name, w(l.name)),
          ],
          onChanged: (x) => setState(() => _look = x),
        ),
        Text(
          w(
            'One file with the map in it. Put it on your site, or send it. No key, no counter, and it works without internet.',
          ),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
