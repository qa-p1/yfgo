import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/location.dart';
import '../core/net/client.dart';
import '../core/open.dart';
import '../core/point.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../world/around.dart';
import '../world/wiki.dart';

/// Words at the end or the beginning of a street's name that are not the person it is named after.
final _street = RegExp(
  r'\b(?:road|rd|marg|street|st|lane|ln|avenue|ave|path|sarani|salai|gali|chowk|circle|bridge|flyover|setu|highway|expressway|boulevard|blvd|drive|way|square|place|nagar|colony|extension|extn|north|south|east|west|inner|outer|old|new|rue de la|rue du|rue de|rue|avenue de|straße|strasse|platz|allee|via|calle|plaza|rua)\b\.?',
  caseSensitive: false,
);

/// Who a street may be named after, from its name alone. Null when nothing is left, or only a number.
String? personIn(String street) {
  final s = street
      .replaceAll(RegExp(r'\([^)]*\)'), ' ')
      .replaceAll(_street, ' ')
      .replaceAll(RegExp(r'\b(?:no|number|sector|block|phase|ward)\b\.?\s*\w*', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'(?:straße|strasse|platz|weg)$', caseSensitive: false), '')
      .trim();
  return s.length < 4 || RegExp(r'\d').hasMatch(s) ? null : s;
}

/// Streets near you, and who or what they are named after.
class NamesPage extends ConsumerStatefulWidget {
  const NamesPage({super.key});
  @override
  ConsumerState<NamesPage> createState() => _NamesPageState();
}

class _NamesPageState extends ConsumerState<NamesPage> with OnMap {
  late Point _at = ref.read(meProvider).at ?? hands.middle;
  List<Spot> _l = const [];
  final _told = <String, Story?>{};
  String? _open;
  bool _busy = true;
  AppFailure? _failure;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _look() : null);
  }

  Future<void> _look() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final l = await placesAt(ref, _at, kinds: const ['street'], within: 1500, most: 160);
      if (!mounted) return;
      final seen = <String>{};
      setState(() {
        _busy = false;
        _l = [
          for (final n in l)
            if (personIn(n.place.name) != null && seen.add(n.place.name)) Spot.of(n.place),
        ].take(40).toList();
      });
      redraw();
      unawaited(hands.fly(_at, zoom: 15.2));
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _failure = AppFailure.of(e);
          _busy = false;
        });
      }
    }
  }

  Future<void> _tell(Spot s) async {
    setState(() => _open = _open == s.name ? null : s.name);
    unawaited(hands.fly(s.at, zoom: 16));
    if (_told.containsKey(s.name)) return;
    final wiki = Wiki(ref.read(clientProvider)), who = personIn(s.names['en'] ?? s.name)!;
    try {
      Story? x;
      for (final l in {Words.language, 'en'}) {
        x ??= await wiki.summary(l, who);
      }
      if (mounted) setState(() => _told[s.name] = x);
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
  }

  @override
  List<String> get overlays => const ['dots', 'pins'];
  @override
  void drawOnMap() => showSpots(hands, _l, pins: 0);

  @override
  bool onMapTap(MapTap tap) {
    _at = tap.at;
    _look();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return MapPage(
      head: PageTop(w('Street name stories')),
      children: [
        if (_busy)
          const RowsComing(rows: 5)
        else if (_failure != null)
          CalmCard(_failure!.say, icon: Ph.warning, action: w('Try again'), onAction: _look)
        else if (_l.isEmpty)
          CalmCard(
            w('No street with a story in its name is near.'),
            icon: Ph.signpost,
            detail: w('Tap the map to look somewhere else.'),
          )
        else
          RowsCard([
            for (final s in _l)
              PlainRow(
                lead: const YfBadge(Ph.signpost),
                title: PlainRow.titleText(context, s.title),
                under: _open != s.name
                    ? null
                    : _told.containsKey(s.name)
                    ? _told[s.name] == null
                          ? PlainRow.underText(context, w('The encyclopedia has nothing under this name.'), lines: 3)
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 6,
                              children: [
                                PlainRow.underText(context, w('Perhaps after {name}:', {'name': _told[s.name]!.title})),
                                PlainRow.underText(context, _told[s.name]!.short, lines: 9),
                                YfQuietButton(
                                  label: w('Read more'),
                                  onTap: () => openOut(context, _told[s.name]!.link),
                                ),
                              ],
                            )
                    : PlainRow.underText(context, w('Looking it up …')),
                onTap: () => _tell(s),
                trailing: YfIconButton(
                  icon: Ph.arrowRight,
                  label: w('Open the street'),
                  onTap: () => context.push('/place', extra: s),
                ),
              ),
          ]),
        Text(
          w('A guess from the name alone, told by Wikipedia (CC BY-SA). Tap the map to look somewhere else.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
