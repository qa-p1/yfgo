import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/bridge/api/hours.dart';
import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/bridge/api/sky.dart';
import '../core/clock.dart';
import '../core/entries.dart';
import '../core/hours.dart';
import '../core/leave.dart';
import '../core/location.dart';
import '../core/open.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/ui/chip.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../directions/directions.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../map/yf_map.dart';
import '../search/search.dart';
import '../world/heights.dart';
import '../world/regions.dart';
import 'cards.dart';
import 'facts.dart';
import 'hours_sheet.dart';
import 'info.dart';
import 'inside_page.dart';
import 'mine.dart';
import 'place.dart';

/// One place with everything that is known, or a point on the map with its address and codes.
class PlacePage extends ConsumerStatefulWidget {
  const PlacePage({super.key, required this.spot});
  final Spot spot;
  @override
  ConsumerState<PlacePage> createState() => _PlacePageState();
}

class _PlacePageState extends ConsumerState<PlacePage> with OnMap {
  Spot get _spot => ref.read(placeProvider(widget.spot)).value?.spot ?? widget.spot;
  Timer? _turn;
  bool _flown = false;

  @override
  List<String> get overlays => const ['pins', 'area', 'lines'];

  @override
  void initState() {
    super.initState();
    hands.byHand.addListener(_hand);
  }

  @override
  void dispose() {
    _turn?.cancel();
    hands.byHand.removeListener(_hand);
    super.dispose();
  }

  /// A finger on the map ends the slow turn.
  void _hand() => hands.byHand.value ? _turn?.cancel() : null;

  @override
  void drawOnMap() {
    final s = _spot, about = ref.read(placeProvider(widget.spot)).value?.on(ref.read(groundProvider(widget.spot)).value);
    hands.mark([
      Pin(s.at, icon: s.kind, id: 's0'),
      if (about?.door case final d?) Pin(d.at, icon: 'gate', text: d.title, size: 0.6, id: 's1', spot: d),
    ]);
    if (about != null && about.lines.isNotEmpty) {
      hands.put(
        'lines',
        collection([
          for (final l in about.lines) lineOf(l, {'w': 6}),
        ]),
      );
    } else if (about != null && about.outline.isNotEmpty) {
      hands.shape('area', [about.outline], filled: 0.10, edge: 2);
    }
    if (!_flown) {
      _flown = true;
      _fly(s);
    } else if (about != null && about.lines.isNotEmpty && !_fitted) {
      _fitted = true;
      hands.fit([for (final l in about.lines) ...l], most: 16.5);
    }
  }

  bool _fitted = false;

  /// Each place opens with a slow turn around the real building.
  Future<void> _fly(Spot s) async {
    if (s.kind == 'street') return hands.fly(s.at, zoom: 15.2);
    final group = Kinds.of(s.kind).group;
    if (group == 'area') return hands.fly(s.at, zoom: areaZoom(s.kind), pitch: 0);
    if (s.name.isEmpty) return hands.fly(s.at, zoom: math.max(15.5, hands.cam.value?.zoom ?? 16));
    final large = const {'sight', 'park', 'nature', 'faith'}.contains(group);
    final three = ref.read(setting(threeSetting));
    await hands.fly(s.at, zoom: large ? 16.2 : 17, pitch: three ? 58 : 0, bearing: three ? -20 : 0);
    if (!mounted || !three || hands.still) return;
    var bearing = -20.0;
    void on() {
      if (!mounted || !onTop || hands.byHand.value) return;
      bearing += 30;
      hands.glide(s.at, bearing: bearing, pitch: 58, time: 5000);
      if (bearing < 70) _turn = Timer(const Duration(milliseconds: 4950), on);
    }

    _turn = Timer(const Duration(milliseconds: 1300), on);
  }

  @override
  Widget build(BuildContext context) {
    ref
      ..listen(placeProvider(widget.spot), (_, n) => n.hasValue ? redraw() : null)
      ..listen(groundProvider(widget.spot), (_, n) => n.hasValue ? redraw() : null);
    final ground = ref.watch(groundProvider(widget.spot)).value;
    final info = ref.watch(placeProvider(widget.spot)).value?.on(ground), s = info?.spot ?? widget.spot;
    final mine = ref.watch(yourPlaceProvider(s)), saved = mine?.saved ?? false;
    final place = s.about, a = ref.watch(amountsProvider), me = ref.watch(meProvider.select((m) => m.at));
    final kind = Kinds.of(s.kind), point = s.name.isEmpty && s.kind == 'place';
    final trip = ref.watch(wayThereProvider(s)).value;
    final title = mine != null && mine.own.isNotEmpty
        ? mine.own
        : point
        ? (info?.address.street.isNotEmpty ?? false
              ? info!.address.door
              : w('A place on the map'))
        : titleOf(s);
    final other = mine != null && mine.own.isNotEmpty ? s.title : localName(s, title);
    final open = place == null ? null : OpenHours.say(place.hours, place.lon, place.lat, a);
    final p = context.yf;
    void save() async {
      final yours = ref.read(yourPlaces);
      await yours.set(s, {'saved': !saved});
      if (!context.mounted) return;
      showYfToast(
        context,
        saved ? w('Not saved any more.') : w('Saved.'),
        action: w('Undo'),
        onAction: () => yours.set(s, {'saved': saved}),
      );
    }

    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          Row(
            children: [
              Transform.translate(
                offset: const Offset(-8, 0),
                child: YfIconButton(
                  icon: Directionality.of(context) == TextDirection.rtl ? Ph.arrowRight : Ph.arrowLeft,
                  label: w('Back'),
                  onTap: () => leave(context),
                ),
              ),
              const Spacer(),
              YfIconButton(icon: Ph.shareNetwork, label: w('Share'), onTap: () => Place.share(context, s)),
              YfIconButton(
                icon: saved ? PhFill.bookmarkSimple : Ph.bookmarkSimple,
                iconColor: saved ? p.accent : null,
                label: saved ? w('Do not save any more') : w('Save'),
                onTap: save,
              ),
            ],
          ),
          Semantics(
            header: true,
            child: Text(
              title,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: YfType.headline.copyWith(color: p.ink),
            ),
          ),
          if (other.isNotEmpty) Text(other, style: YfType.body.copyWith(color: p.inkSoft)),
          Text(
            [
              if (!point) kind.title,
              if (me != null) a.way(metresBetween(me, s.at)),
              if (trip?.walk case final t? when t < 90 * 60) w('{t} on foot', {'t': a.time(t)}),
            ].join(', '),
            style: YfType.caption.copyWith(color: p.inkSoft, fontSize: 14),
          ),
          if (info?.gone ?? false) Text(w('You said it is gone.'), style: YfType.strong.copyWith(color: p.ink)),
          if (open != null && !(info?.gone ?? false))
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: open.first,
                    style: TextStyle(
                      color: open.open == null ? p.ink : openColour(context, open: open.open! && !open.soon),
                    ),
                  ),
                  if (open.rest.isNotEmpty) TextSpan(text: ' ${open.rest}'),
                ],
              ),
              style: YfType.strong.copyWith(color: p.ink, fontSize: 14),
            )
          else if (!point && place != null && hoursMatter(kind.group))
            Text(
              place.hours.isEmpty ? w('Hours are not known.') : place.hours,
              style: YfType.caption.copyWith(color: p.inkSoft),
            ),
          const SizedBox(height: 6),
          Row(
            spacing: 8,
            children: [
              Expanded(
                flex: 3,
                child: YfPress(
                  onTap: () => Directions.open(context, info?.door ?? s, by: trip?.by),
                  color: p.accent,
                  haptic: true,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 52),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        spacing: 8,
                        children: [
                          Icon(trip?.by == YfBy.walk ? Ph.personSimpleWalk : Ph.car, size: 20, color: p.onAccent),
                          Flexible(
                            child: Text(
                              w('Directions'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: YfType.strong.copyWith(color: p.onAccent),
                            ),
                          ),
                          if (trip != null)
                            Text(
                              a.time(trip.best),
                              style: YfType.numberSmall.copyWith(color: p.onAccent, fontSize: 14),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                flex: 2,
                child: YfPress(
                  onTap: () => Directions.start(context, info?.door ?? s, by: trip?.by),
                  color: p.surface,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 52),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 8,
                      children: [
                        Icon(Ph.navigationArrow, size: 18, color: p.ink),
                        Flexible(
                          child: Text(
                            w('Start'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: YfType.strong.copyWith(color: p.ink),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      children: [
        _chips(s, place, mine, saved, save),
        if (place != null) LateCard(spot: s, trip: trip),
        if (point) CodesCard(at: s.at) else StoryCard(spot: s),
        if (info?.door != null)
          PlainRow(
            lead: const YfBadge(Ph.door),
            title: PlainRow.titleText(context, w('The way leads to {door}', {'door': info!.door!.title})),
            under: PlainRow.underText(context, w('The entrance with the shortest way for you')),
            onTap: () => hands.fly(info.door!.at, zoom: 18),
          ),
        if (!point) PhotosCard(spot: s),
        FactsCard(spot: s, info: info),
        // These ask others and come late, so they stand where they push nothing away that is read already.
        if (!point) BestTimeCard(spot: s),
        if (!point) InsideCard(spot: s),
        if (!point) TravelCard(spot: s),
        if (!point && reviewsMatter(kind.group)) ReviewsCard(spot: s),
        MineCard(spot: s),
        SimilarCard(spot: s, point: point),
        _more(s, point),
      ],
    );
  }

  Widget _chips(Spot s, YfPlace? place, YourPlace? mine, bool saved, VoidCallback save) {
    final phone = place?.phone ?? '', web = place?.website ?? '';
    final more = {for (final (k, v) in place?.more ?? const <(String, String)>[]) k: v};
    final menu = more['website:menu'] ?? more['menu'] ?? '';
    final book = more['website:booking'] ?? more['reservation:website'] ?? more['booking'] ?? '';
    Future<void> open(String uri) => openOut(context, uri);
    final said = linksOf(more);

    final chips = [
      MapChip(
        icon: saved ? PhFill.bookmarkSimple : Ph.bookmarkSimple,
        label: saved ? w('Saved') : w('Save'),
        onTap: save,
      ),
      if (phone.isNotEmpty)
        MapChip(
          icon: Ph.phone,
          label: w('Call'),
          onTap: () => open('tel:${phone.split(RegExp('[;,]')).first.replaceAll(RegExp(r'[^\d+]'), '')}'),
        ),
      if (web.isNotEmpty) MapChip(icon: Ph.globe, label: w('Website'), onTap: () => open(web)),
      if (menu.startsWith('http')) MapChip(icon: Ph.bookOpenText, label: w('Menu'), onTap: () => open(menu)),
      if (said.whatsapp.isNotEmpty) MapChip(icon: Ph.whatsappLogo, label: 'WhatsApp', onTap: () => open(said.whatsapp)),
      if (book.startsWith('http')) MapChip(icon: Ph.calendarCheck, label: w('Book'), onTap: () => open(book)),
      MapChip(icon: Ph.shareNetwork, label: w('Share'), onTap: () => Place.share(context, s)),
      MapChip(icon: Ph.pencilSimple, label: w('Your name for it'), onTap: () => nameIt(context, s)),
      MapChip(icon: Ph.money, label: w('Cash near here'), onTap: () => Search.nearSpot(context, 'atm', s)),
      if (said.instagram.isNotEmpty)
        MapChip(icon: Ph.instagramLogo, label: 'Instagram', onTap: () => open(said.instagram)),
      if (said.facebook.isNotEmpty) MapChip(icon: Ph.facebookLogo, label: 'Facebook', onTap: () => open(said.facebook)),
      if (said.mail.isNotEmpty)
        MapChip(icon: Ph.envelopeSimple, label: w('Write a mail'), onTap: () => open('mailto:${said.mail}')),
      MapChip(
        icon: Ph.camera,
        label: w('Street photos'),
        onTap: () => context.push('/place/street', extra: s),
      ),
    ];
    return SizedBox(
      height: YfSize.minTap,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: chips.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) => chips[i],
      ),
    );
  }

  Widget _more(Spot s, bool point) {
    final l = [
      for (final (route, icon, label) in [
        ('/arrow', Ph.compass, w('Just an arrow')),
        ('/driver', Ph.car, w('Show the driver')),
        ('/reach', Ph.timer, w('How far from here')),
        ('/score', Ph.house, w('15 minute check')),
        ('/fix/place', Ph.pencilSimple, w('Fix something')),
      ])
        if (hasPage(ref, route))
          MapChip(
            icon: icon,
            label: label,
            onTap: () => context.push(route, extra: s),
          ),
      if (point && hasPage(ref, '/fix/add'))
        MapChip(
          icon: Ph.plus,
          label: w('Add a place'),
          onTap: () => context.push('/fix/add', extra: s),
        ),
    ];
    return l.isEmpty ? const SizedBox.shrink() : Wrap(spacing: 8, runSpacing: 8, children: l);
  }
}

/// Links out of the facts of a place: whole addresses, or only names, as people write both.
({String mail, String instagram, String facebook, String whatsapp}) linksOf(Map<String, String> more) {
  String first(List<String> keys) =>
      keys.map((k) => (more[k] ?? '').split(';').first.trim()).firstWhere((v) => v.isNotEmpty, orElse: () => '');
  String page(String v, String host) => v.isEmpty
      ? ''
      : v.startsWith('http')
      ? v
      : v.contains('$host/')
      ? 'https://$v'
      : RegExp(r'^@?[\w.\-]+$').hasMatch(v)
      ? 'https://www.$host/${v.replaceFirst('@', '')}'
      : '';
  final mail = first(['email', 'contact:email']), wa = first(['contact:whatsapp', 'whatsapp']);
  return (
    mail: RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(mail) ? mail : '',
    instagram: page(first(['contact:instagram', 'instagram']), 'instagram.com'),
    facebook: page(first(['contact:facebook', 'facebook']), 'facebook.com'),
    whatsapp: wa.startsWith('http')
        ? wa
        : wa.replaceAll(RegExp(r'\D'), '').length > 8
        ? 'https://wa.me/${wa.replaceAll(RegExp(r'\D'), '')}'
        : '',
  );
}

/// What travellers wrote about it for Wikivoyage: it lies in the world files, so it is there without internet, too.
class TravelCard extends StatelessWidget {
  const TravelCard({super.key, required this.spot});
  final Spot spot;

  @override
  Widget build(BuildContext context) {
    final more = {for (final (k, v) in spot.about?.more ?? const <(String, String)>[]) k: v};
    final text = more['voyage'] ?? '', page = more['voyage:page'] ?? '';
    final rows = [
      (Ph.money, more['voyage:price'], w('Price')),
      (Ph.clock, more['voyage:hours'], w('Hours, as travellers say')),
      (Ph.signpost, more['voyage:way'], w('How to find it')),
    ].where((r) => r.$2?.isNotEmpty ?? false).toList();
    if (page.isEmpty || (text.isEmpty && rows.isEmpty)) return const SizedBox.shrink();
    final p = context.yf;
    return YfCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Text(w('What travellers say'), style: YfType.heading.copyWith(color: p.ink)),
          if (text.isNotEmpty) Text(text, style: YfType.body.copyWith(color: p.ink)),
          for (final (icon, what, about) in rows)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(icon, size: 18, color: p.inkSoft, semanticLabel: about),
                ),
                Expanded(
                  child: Text(what!, style: YfType.body.copyWith(color: p.ink)),
                ),
              ],
            ),
          Semantics(
            link: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () =>
                  openOut(context, Uri.https('en.wikivoyage.org', '/wiki/${page.replaceAll(' ', '_')}').toString()),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  w('From Wikivoyage, {page} (CC BY-SA 4.0)', {'page': page}),
                  style: YfType.caption.copyWith(color: p.inkSoft, decoration: TextDecoration.underline),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// How far the map goes in for an area.
double areaZoom(String kind) => switch (kind) {
  'country' => 4.5,
  'state' => 6.5,
  'city' => 11,
  'town' => 12.5,
  'village' => 14,
  'house' => 17.5,
  _ => 14,
};

/// Hours are asked for where people go in: not for a street or a hill.
bool hoursMatter(String group) => !const {'area', 'nature', 'noise', 'move'}.contains(group);
bool reviewsMatter(String group) =>
    const {'food', 'shop', 'stay', 'sight', 'fun', 'body', 'health', 'faith'}.contains(group);

/// The name in the script of the place, when the title is in another one.
String localName(Spot s, String title) {
  if (s.name.isEmpty) return '';
  if (s.name != title) return s.name;
  final z = yfZone(lon: s.at.$1, lat: s.at.$2, when: 0).country;
  final l = const {
    'IN': 'hi', 'JP': 'ja', 'CN': 'zh', 'KR': 'ko', 'RU': 'ru', 'UA': 'uk', 'GR': 'el', 'TH': 'th', 'IL': 'he', //
    'SA': 'ar', 'EG': 'ar', 'AE': 'ar', 'IR': 'fa', 'PK': 'ur', 'BD': 'bn', 'NP': 'ne', 'LK': 'si', 'GE': 'ka', //
  }[z];
  final n = l == null ? null : s.names[l];
  return n == null || n == title ? '' : n;
}

/// The facts of a place as rows: each says where it is from when it is tapped.
class FactsCard extends ConsumerWidget {
  const FactsCard({super.key, required this.spot, this.info});
  final Spot spot;
  final PlaceInfo? info;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(amountsProvider), p = spot.about, height = ref.watch(heightAtProvider(spot.at)).value;
    final facts = factsOf(spot, info, a, height: height);
    final now = Clock.unix, z = OpenHours.zone(spot.at.$1, spot.at.$2, now);
    final sun = yfSunDay(
      lon: spot.at.$1,
      lat: spot.at.$2,
      date: yfDateAt(lon: spot.at.$1, lat: spot.at.$2, when: now),
    );
    final there =
        z != OpenHours.zone(ref.read(meProvider).at?.$1 ?? spot.at.$1, ref.read(meProvider).at?.$2 ?? spot.at.$2, now);
    final code = yfWriteCode(lon: spot.at.$1, lat: spot.at.$2, form: YfForm.digipin);
    return RowsCard([
      if (p != null && p.hours.isNotEmpty)
        PlainRow(
          lead: const YfBadge(Ph.clock),
          title: PlainRow.titleText(context, todaysHours(p, a) ?? w('Opening hours')),
          under: PlainRow.underText(context, holidaySays(p) ?? w('All days and holidays')),
          onTap: () => showHours(context, spot),
        ),
      for (final f in facts)
        PlainRow(
          lead: YfBadge(f.icon),
          title: PlainRow.titleText(context, f.title, lines: 3),
          under: f.under.isEmpty ? null : PlainRow.underText(context, f.under, lines: 3),
          onTap: () => showSource(context, ref, spot, f),
        ),
      PlainRow(
        lead: const YfBadge(Ph.sun),
        title: PlainRow.titleText(
          context,
          sun.rise == null || sun.set_ == null
              ? (sun.alwaysUp ? w('The sun does not set today') : w('The sun does not rise today'))
              : w('Sun {rise} to {set}', {'rise': a.hour(sun.rise!, zone: z), 'set': a.hour(sun.set_!, zone: z)}),
        ),
        under: there ? PlainRow.underText(context, w('It is {t} there now', {'t': a.hour(now, zone: z)})) : null,
      ),
      if (spot.name.isNotEmpty)
        PlainRow(
          lead: const YfBadge(Ph.crosshair),
          title: PlainRow.titleText(
            context,
            code.isNotEmpty ? code : yfWriteCode(lon: spot.at.$1, lat: spot.at.$2, form: YfForm.plus),
          ),
          under: PlainRow.underText(
            context,
            code.isNotEmpty ? w('DIGIPIN, and every other code') : w('Plus code, and every other code'),
          ),
          onTap: () => showCodes(context, spot.at),
        ),
      PlainRow(
        lead: const YfBadge(Ph.info),
        title: PlainRow.titleText(context, w('Where these facts come from')),
        under: PlainRow.underText(context, sourceLine(spot, ref.watch(regionsProvider))),
        onTap: () => showSource(context, ref, spot, null),
      ),
    ]);
  }
}
