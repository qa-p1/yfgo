import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/search.dart';
import '../core/bridge/api/codes.dart';
import '../core/bridge/api/route.dart';
import '../core/open.dart';
import '../core/point.dart';
import '../core/spot.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';
import '../world/regions.dart';
import 'info.dart';

/// One fact, with where it is from.
class Fact {
  const Fact(this.icon, this.title, {this.under = '', this.from = 'openstreetmap', this.key = ''});
  final IconData icon;
  final String title, under;

  /// `openstreetmap`, `overture`, `heights`, `map`, `streets`.
  final String from;

  /// The key of OpenStreetMap that says it.
  final String key;
}

bool? _yes(String? v) => switch (v) {
  null || '' => null,
  'no' || 'none' => false,
  'yes' || 'designated' || 'limited' || 'only' => true,
  _ => null,
};

/// Everything that is known of a place, in the order in which people want it. What is not known is not guessed: the few things
/// that people ask for most say that they are not known.
List<Fact> factsOf(Spot s, PlaceInfo? info, Amounts a, {double? height}) {
  final p = s.about, more = {for (final (k, v) in p?.more ?? const <(String, String)>[]) k: v};
  final flags = {...?p?.flags}, src = s.source == 'overture' ? 'overture' : 'openstreetmap';
  String of(String part) => p?.fromOverture.contains(part) ?? false ? 'overture' : src;
  final out = <Fact>[];
  void add(IconData i, String title, {String under = '', String? from, String key = ''}) =>
      out.add(Fact(i, title, under: under, from: from ?? src, key: key));
  String list(String v) => v
      .split(RegExp(r'\s*[;,]\s*'))
      .where((x) => x.isNotEmpty)
      .map((x) => x.replaceAll('_', ' '))
      .map((x) => x[0].toUpperCase() + x.substring(1))
      .join(', ');

  final line = p != null && (p.street.isNotEmpty || p.house.isNotEmpty)
      ? [
          yfDoor(house: p.house, street: p.street, lon: p.lon, lat: p.lat),
          [p.area, p.postcode].where((x) => x.isNotEmpty).join(' '),
        ].where((x) => x.isNotEmpty).join(', ')
      : info?.address.line ?? '';
  if (line.isNotEmpty) {
    add(Ph.mapPin, line, from: p != null && p.street.isNotEmpty ? of('address') : 'map', key: 'addr:street');
  }
  if (p != null && p.phone.isNotEmpty) add(Ph.phone, p.phone, from: of('phone'), key: 'phone');
  if (p != null && p.website.isNotEmpty) {
    add(
      Ph.globe,
      p.website.replaceFirst(RegExp(r'^https?://(www\.)?'), '').replaceFirst(RegExp(r'/$'), ''),
      from: of('website'),
      key: 'website',
    );
  }
  if (more['cuisine'] case final v?) add(Ph.forkKnife, list(v), under: w('What they cook'), key: 'cuisine');
  final eat = [
    if (flags.contains('vegetarian')) w('vegetarian'),
    if (flags.contains('vegan')) w('vegan'),
    if (flags.contains('jain')) w('Jain'),
    if (flags.contains('halal')) w('halal'),
    if (flags.contains('kosher')) w('kosher'),
  ];
  if (eat.isNotEmpty) add(Ph.carrot, _first(eat.join(', ')), key: 'diet');
  final pay = [if (flags.contains('card')) w('cards'), if (flags.contains('cash')) w('cash')];
  if (pay.isNotEmpty) add(Ph.creditCard, w('Takes {what}', {'what': pay.join(', ')}), key: 'payment');
  final fee = more['charge'] ?? more['fee'];
  if (flags.contains('free')) {
    add(Ph.ticket, w('Free'), key: 'fee');
  } else if (fee != null) {
    add(Ph.ticket, switch (_yes(fee)) {
      true => w('It costs something'),
      false => w('Free'),
      _ => fee,
    }, key: more['charge'] != null ? 'charge' : 'fee');
  }
  final nice = [
    if (flags.contains('outdoor')) w('seats outside'),
    if (flags.contains('wifi')) w('Wi-Fi'),
    if (flags.contains('ac')) w('cool inside'),
    if (flags.contains('dogs')) w('dogs welcome'),
    if (flags.contains('takeaway')) w('takeaway'),
    if (flags.contains('delivery')) w('delivery'),
    if (flags.contains('baby')) w('baby changing'),
    if (flags.contains('breakfast')) w('breakfast'),
    if (flags.contains('alcohol')) w('serves alcohol'),
    if (flags.contains('smoking')) w('smoking area'),
    if (flags.contains('covered')) w('has a roof'),
    if (flags.contains('lit')) w('lit at night'),
    if (flags.contains('shower')) w('showers'),
    if (flags.contains('women')) w('for women'),
    if (flags.contains('quiet')) w('quiet'),
  ];
  if (nice.isNotEmpty) add(Ph.sparkle, _first(nice.join(', ')));
  if (s.name.isNotEmpty && s.kind != 'street') {
    final chair = more['wheelchair:description'];
    add(
      Ph.wheelchair,
      flags.contains('wheelchair') ? w('Step free') : w('Step free: not known'),
      under: chair ?? (flags.contains('wheelchair') ? w('Getting in') : w('Do you know it? Others need to know.')),
      key: 'wheelchair',
    );
  }
  final built = more['start_date'], who = more['architect'];
  if (built != null || who != null) {
    add(
      Ph.hourglass,
      [
        if (built != null) w('Built {when}', {'when': built}),
        if (who != null) w('by {who}', {'who': who}),
      ].join(' '),
      under: w('History'),
      key: 'start_date',
    );
  }
  if (more['artist_name'] case final v?) add(Ph.paintBrush, v, under: w('The artist'), key: 'artist_name');
  if (more['inscription'] case final v?) add(Ph.quotes, v, under: w('What is written on it'), key: 'inscription');
  if (more['stars'] case final v?) add(Ph.star, w('{n} stars', {'n': v}), under: w('As the hotel says'), key: 'stars');
  if (more['operator'] case final v? when v != s.name) add(Ph.buildings, v, under: w('Who runs it'), key: 'operator');
  if (more['capacity'] case final v?) add(Ph.users, w('Room for {n}', {'n': v}), key: 'capacity');
  if (more['maxstay'] case final v?) add(Ph.timer, v, under: w('Longest stay'), key: 'maxstay');
  // Chargers: which plugs, how many of each, how strong.
  final plugs = [
    for (final (k, name) in const [
      ('type2', 'Type 2'),
      ('type2_cable', 'Type 2'),
      ('type2_combo', 'CCS'),
      ('chademo', 'CHAdeMO'),
      ('type1', 'Type 1'),
      ('tesla_supercharger', 'Tesla'),
      ('type1_combo', 'CCS 1'),
      ('nacs', 'NACS'),
      ('schuko', 'Schuko'),
      ('gb_ac', 'GB/T AC'),
      ('gb_dc', 'GB/T DC'),
      ('bharat_ac', 'Bharat AC'),
      ('bharat_dc', 'Bharat DC'),
      ('socket', 'Wall plug'),
    ])
      if (more['socket:$k'] case final n? when n != 'no' && n != '0')
        int.tryParse(n) == null ? w(name) : '${w(name)} × $n',
  ];
  if (plugs.isNotEmpty) {
    add(
      Ph.plug,
      plugs.toSet().join(', '),
      under: more['charging_station:output']?.replaceAll('_', ' ') ?? w('Plugs'),
      key: 'socket',
    );
  }
  if (more['rooms'] case final v? when int.tryParse(v) != null) {
    add(Ph.bed, wn(int.parse(v), 'One room', '{n} rooms'), key: 'rooms');
  }
  if (more['toilets:wheelchair'] == 'yes') add(Ph.toilet, w('A toilet for wheelchairs'), key: 'toilets:wheelchair');
  if (more['drive_through'] == 'yes') add(Ph.car, w('Drive through'), key: 'drive_through');
  if (more['emergency'] == 'yes') add(Ph.siren, w('Takes emergencies'), key: 'emergency');
  if (more['min_age'] case final v? when int.tryParse(v) != null) {
    add(Ph.identificationCard, w('From {n} years on', {'n': v}), key: 'min_age');
  }
  if (more['description'] case final v? when v.length > 3)
    add(Ph.textAlignLeft, v, under: w('In short'), key: 'description');
  if (more['population'] case final v? when int.tryParse(v) != null) {
    add(Ph.users, w('{n} people', {'n': a.number(int.parse(v))}), key: 'population');
  }
  if (more['religion'] case final v?) add(Ph.handsPraying, list(v), key: 'religion');
  final tall = double.tryParse((more['height'] ?? '').split(' ').first) ?? info?.tall;
  if (tall != null)
    add(
      Ph.ruler,
      w('{h} high', {'h': a.height(tall)}),
      under: w('The building'),
      key: 'height',
      from: more['height'] == null ? 'map' : null,
    );
  final ele = double.tryParse(more['ele'] ?? '') ?? height;
  if (ele != null) {
    add(
      Ph.mountains,
      w('{h} above the sea', {'h': a.height(ele)}),
      from: more['ele'] != null ? null : 'heights',
      key: 'ele',
    );
  }
  if (info?.street case final YfOn on when s.kind != 'street') {
    final (says, busy) = switch (on.kind) {
      YfStreetKind.motorway || YfStreetKind.trunk => (w('On a very busy road'), true),
      YfStreetKind.primary => (w('On a busy main road'), true),
      YfStreetKind.secondary => (w('On a wide street with traffic'), true),
      YfStreetKind.tertiary => (w('On a street with some traffic'), false),
      _ => (w('On a quiet street'), false),
    };
    add(
      busy ? Ph.carProfile : Ph.leaf,
      says,
      under: w('By the kind of the street, not by counting cars'),
      from: 'streets',
    );
  }
  return out;
}

String _first(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// "OpenStreetMap, data of 24 Dec 2026".
String sourceLine(Spot s, List<Region> regions) {
  final who = switch (s.source) {
    'overture' => w('Open lists of places'),
    'you' => w('You'),
    'link' => w('The link you opened'),
    _ => 'OpenStreetMap',
  };
  final made = regions.where((r) => r.made > 0).map((r) => r.made).firstOrNull;
  return made == null || s.about == null ? who : w('{who}, data of {date}', {'who': who, 'date': day(made)});
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "24 Dec 2026", in words of the app.
String day(int unix) {
  final d = DateTime.fromMillisecondsSinceEpoch(unix * 1000, isUtc: true);
  return '${d.day} ${w(_months[d.month - 1])} ${d.year}';
}

/// The page of a thing on openstreetmap.org, when it has one.
String? osmPage(Spot s) {
  final id = s.id;
  if (id == null || id <= 0) return null;
  final type = const {1: 'node', 2: 'way', 3: 'relation'}[id >> 44];
  return type == null ? null : 'https://www.openstreetmap.org/$type/${id & ((1 << 44) - 1)}';
}

/// Where one fact, or all of them, come from, with the date.
void showSource(BuildContext context, WidgetRef ref, Spot s, Fact? f) {
  final regions = ref.read(regionsProvider);
  final made = regions.where((r) => r.made > 0).map((r) => r.made).firstOrNull;
  final date = made == null ? w('The date is not known') : w('Data of {date}', {'date': day(made)});
  (IconData, String, String) about(String from) => switch (from) {
    'overture' => (Ph.stackSimple, w('Open lists of places'), 'Overture Maps, Foursquare, All the Places. $date'),
    'heights' => (Ph.mountains, w('Open height data'), 'Mapterhorn, Copernicus, SRTM'),
    'streets' => (Ph.path, 'OpenStreetMap, BRouter', w('The street next to it. {date}', {'date': date})),
    'map' => (Ph.mapTrifold, w('Worked out from the map'), 'OpenStreetMap. $date'),
    'you' => (Ph.user, w('You'), w('It is only on this device')),
    _ => (Ph.mapPin, 'OpenStreetMap', w('Written by people who know the place. {date}', {'date': date})),
  };
  final page = osmPage(s);
  final from = f == null
      ? [
          s.source.isEmpty ? 'openstreetmap' : s.source,
          if (s.about?.fromOverture.isNotEmpty ?? false) 'overture',
          'heights',
        ]
      : [f.from];
  showYfSheet<void>(
    context,
    builder: (context) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 14,
      children: [
        Text(w('Where this comes from'), style: YfType.heading.copyWith(color: context.yf.ink)),
        if (f != null) Text(f.title, style: YfType.body.copyWith(color: context.yf.ink)),
        for (final x in from)
          PlainRow(
            lead: YfBadge(about(x).$1),
            title: PlainRow.titleText(context, about(x).$2),
            under: PlainRow.underText(context, about(x).$3, lines: 4),
          ),
        if (f == null)
          PlainRow.underText(
            context,
            w(
              'The story is from Wikipedia, pictures from Wikimedia Commons, reviews from Mangrove. What nobody wrote down is said to be not known.',
            ),
            lines: 5,
          ),
        if (page != null && (f == null || f.from == 'openstreetmap'))
          YfQuietButton(
            label: w('See it on openstreetmap.org'),
            icon: Ph.arrowSquareOut,
            onTap: () => openOut(context, page),
          ),
      ],
    ),
  );
}

/// All codes of a point, each copied with a tap.
List<(String, String)> codesOf(Point at) => [
  for (final (name, form) in [
    ('DIGIPIN', YfForm.digipin),
    ('Plus code', YfForm.plus),
    (w('Degrees'), YfForm.degrees),
    (w('Minutes and seconds'), YfForm.seconds),
    (w('Minutes'), YfForm.minutes),
    ('UTM', YfForm.utm),
    ('MGRS', YfForm.mgrs),
    ('Geohash', YfForm.geohash),
  ])
    if (yfWriteCode(lon: at.$1, lat: at.$2, form: form) case final c when c.isNotEmpty) (name, c),
  (w('Link'), 'geo:${at.$2.toStringAsFixed(6)},${at.$1.toStringAsFixed(6)}'),
];

class CodesCard extends StatelessWidget {
  const CodesCard({super.key, required this.at, this.plain = false});
  final Point at;

  /// Without a card, for a sheet.
  final bool plain;
  @override
  Widget build(BuildContext context) {
    final rows = [
      for (final (name, code) in codesOf(at))
        PlainRow(
          lead: const YfBadge(Ph.crosshair),
          title: PlainRow.titleText(context, code),
          under: PlainRow.underText(context, name),
          trailing: Icon(Ph.copy, size: 18, color: context.yf.inkSoft),
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: code));
            if (context.mounted) showYfToast(context, w('Copied.'));
          },
        ),
    ];
    return plain
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: rows)
        : RowsCard(rows);
  }
}

void showCodes(BuildContext context, Point at) => showYfSheet<void>(
  context,
  builder: (context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: 12,
    children: [
      Text(w('Every code of this point'), style: YfType.heading.copyWith(color: context.yf.ink)),
      CodesCard(at: at, plain: true),
    ],
  ),
);
