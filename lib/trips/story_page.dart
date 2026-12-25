import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/folder.dart';
import '../core/hours.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/looks/look.dart';
import '../map/ui/place_row.dart';
import '../world/film.dart';
import '../world/film_page.dart';
import '../world/files.dart';
import 'paper.dart';
import 'story.dart';
import 'trip.dart';

String _long(WidgetRef ref, Trip t, int day) => ref.read(amountsProvider).day(t.midnight(day) + 43200);

/// Puts the days of a trip together, and then flies along them.
class TripFilmPage extends ConsumerStatefulWidget {
  const TripFilmPage({super.key, required this.trip});
  final String trip;
  @override
  ConsumerState<TripFilmPage> createState() => _TripFilmPageState();
}

class _TripFilmPageState extends ConsumerState<TripFilmPage> {
  Film? _film;
  bool _none = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bring());
  }

  Future<void> _bring() async {
    final t = ref.read(tripProvider(widget.trip));
    if (t == null) return setState(() => _none = true);
    final l = await chaptersOf(ref, t, (d) => _long(ref, t, d));
    if (!mounted) return;
    setState(() {
      _none = l.isEmpty;
      _film = l.isEmpty ? null : Film(t.name, l);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_film case final f?) return FilmPage(film: f);
    return MapPage(head: PageTop(w('Watch it')), children: [if (_none) _noPlaces() else const RowsComing(rows: 3)]);
  }
}

Widget _noPlaces() => CalmCard(
  w('There is no place in this trip yet.'),
  icon: Ph.suitcaseRolling,
  detail: w('Add places to its days first.'),
);

/// The book of a trip: what will be in it, and the button that makes the PDF.
class TripPaperPage extends ConsumerStatefulWidget {
  const TripPaperPage({super.key, required this.trip});
  final String trip;
  @override
  ConsumerState<TripPaperPage> createState() => _TripPaperPageState();
}

class _TripPaperPageState extends ConsumerState<TripPaperPage> {
  List<Chapter>? _days;
  bool _dark = false;
  double? _part;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final t = ref.read(tripProvider(widget.trip));
      final l = t == null ? const <Chapter>[] : await chaptersOf(ref, t, (d) => _long(ref, t, d));
      if (mounted) setState(() => _days = l);
    });
  }

  Future<void> _make(Trip t, List<Chapter> l) async {
    final a = ref.read(amountsProvider);
    setState(() => _part = 0);
    try {
      final Uint8List b = await PaperTrip(
        name: t.name,
        when: t.days == 1 ? _long(ref, t, 0) : '${_long(ref, t, 0)} – ${_long(ref, t, t.days - 1)}',
        days: l,
        people: t.people,
        hour: (x) => a.hour(x, zone: OpenHours.zone(t.where.at.$1, t.where.at.$2, x)),
        look: Look.of(_dark ? 'Ink' : 'Paper'),
        photos: Folder.folder('photos').path,
        onPart: (x) => mounted ? setState(() => _part = x) : null,
      ).make();
      await shareFile('${t.name.replaceAll(RegExp(r'[^\w\- ]', unicode: true), '').trim()}.pdf', b);
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
    if (mounted) setState(() => _part = null);
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tripProvider(widget.trip)), l = _days, p = context.yf;
    final photos = l?.fold<int>(0, (s, c) => s + c.stops.fold(0, (s, x) => s + x.photos.length)) ?? 0;
    return MapPage(
      head: PageTop(w('Trip as a book')),
      bottom: t == null || l == null || l.isEmpty
          ? null
          : YfPrimaryButton(
              label: _part == null ? w('Make the PDF') : w('{n} % done', {'n': (_part! * 100).round()}),
              icon: Ph.filePdf,
              onTap: _part == null ? () => _make(t, l) : null,
            ),
      children: [
        if (l == null)
          const RowsComing(rows: 3)
        else if (t == null || l.isEmpty)
          _noPlaces()
        else ...[
          Text(t.name, style: YfType.headline.copyWith(color: p.ink)),
          Text(
            [
              w('A4, a map of the whole way first, then every day with its map, times and notes.'),
              photos == 0
                  ? w('Photos that you add to a place come into it, too.')
                  : wn(photos, 'One photo is in it.', '{n} photos are in it.'),
            ].join(' '),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
          RowsCard([
            for (final c in l)
              PlainRow(
                lead: const YfBadge(Ph.bookOpen),
                title: PlainRow.titleText(context, c.title),
                under: PlainRow.underText(context, wn(c.stops.length, '{n} place', '{n} places')),
              ),
          ]),
          YfSegmented<bool>(
            value: _dark,
            values: const [false, true],
            labels: [w('Light paper'), w('Black pages')],
            onChanged: (x) => setState(() => _dark = x),
          ),
        ],
      ],
    );
  }
}
