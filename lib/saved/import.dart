import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../core/bridge/api/files.dart';
import '../core/bridge/api/stop.dart' show YfError;
import '../core/point.dart';

/// A place out of another app.
class Brought {
  const Brought({
    required this.name,
    this.at,
    this.about = false,
    this.address = '',
    this.note = '',
    this.link = '',
    this.rating = 0,
    this.role = '',
  });
  final String name, address, note, link, role;

  /// Null when the file does not say where it is.
  final Point? at;

  /// [at] is only near it, within some hundred metres.
  final bool about;
  final int rating;
}

/// A list out of another app.
class BroughtList {
  BroughtList(this.name, this.places, {this.app = ''});
  final String name, app;
  final List<Brought> places;
}

/// Where a cell of S2 lies. The links of Google Maps name a place by one, and that is all that the lists of Takeout say about where
/// a place is. https://s2geometry.io/devguide/s2cell_hierarchy
Point? cellAt(String hex) {
  final id = BigInt.tryParse(hex.replaceFirst('0x', ''), radix: 16);
  if (id == null || id <= BigInt.zero || id.bitLength > 64) return null;
  final face = (id >> 61).toInt();
  if (face > 5) return null;
  const order = [
    [0, 1, 3, 2],
    [0, 2, 3, 1],
    [3, 2, 0, 1],
    [3, 1, 0, 2],
  ];
  const turn = [1, 0, 0, 3];
  var i = 0, j = 0, now = face & 1;
  final three = BigInt.from(3);
  for (var k = 29; k >= 0; k--) {
    final p = ((id >> (2 * k + 1)) & three).toInt(), ij = order[now][p];
    i = i * 2 + (ij >> 1);
    j = j * 2 + (ij & 1);
    now ^= turn[p];
  }
  double flat(double u) => u >= 0.5 ? (4 * u * u - 1) / 3 : (1 - 4 * (1 - u) * (1 - u)) / 3;
  final u = flat((i + 0.5) / (1 << 30)), v = flat((j + 0.5) / (1 << 30));
  final (x, y, z) = switch (face) {
    0 => (1.0, u, v),
    1 => (-u, 1.0, v),
    2 => (-u, -v, 1.0),
    3 => (-1.0, -v, -u),
    4 => (v, -1.0, -u),
    _ => (v, u, -1.0),
  };
  const deg = 180 / math.pi;
  return (math.atan2(y, x) * deg, math.atan2(z, math.sqrt(x * x + y * y)) * deg);
}

/// What a link of Google Maps says about where it is, and whether that is exact.
(Point, bool)? whereIn(String link) {
  final l = link.replaceAllMapped(RegExp('%(2C|21|3A|20)', caseSensitive: false), (m) => Uri.decodeComponent(m[0]!));
  final m =
      RegExp(r'!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)').firstMatch(l) ??
      RegExp(r'(?:/search/|[?&](?:q|query|ll|center)=|/@)(-?\d{1,2}\.\d+),\s*\+?(-?\d{1,3}\.\d+)').firstMatch(l);
  if (m != null) {
    final lat = double.parse(m[1]!), lon = double.parse(m[2]!);
    if (lat.abs() <= 90 && lon.abs() <= 180) return ((lon, lat), true);
  }
  final c = RegExp(r'0x([0-9a-f]{12,16}):0x[0-9a-f]+', caseSensitive: false).firstMatch(l);
  final at = c == null ? null : cellAt(c[1]!);
  return at == null ? null : (at, false);
}

/// Everything in a file of another app: a GPX, KML, KMZ, GeoJSON or CSV, or a ZIP with any of them, such as the one of Google
/// Takeout. Lists stay lists.
Future<List<BroughtList>> readBrought(String path, String name) async {
  final bytes = await File(path).readAsBytes(), out = <BroughtList>[];
  final zip = bytes.length > 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;
  if (zip && !name.toLowerCase().endsWith('.kmz')) {
    for (final f in ZipDecoder().decodeBytes(bytes)) {
      if (!f.isFile || f.size > 60000000 || !_known.hasMatch(f.name)) continue;
      out.addAll(await _one(f.readBytes() ?? Uint8List(0), f.name));
    }
  } else {
    out.addAll(await _one(bytes, name));
  }
  // A file can say the same list twice, in two forms.
  final by = <String, BroughtList>{};
  for (final l in out) {
    if (l.places.isEmpty) continue;
    final old = by[l.name.toLowerCase()];
    old == null ? by[l.name.toLowerCase()] = l : old.places.addAll(l.places);
  }
  return by.values.toList();
}

final _known = RegExp(r'\.(json|geojson|csv|kml|kmz|gpx)$', caseSensitive: false);

String _bare(String path) => path.split(RegExp(r'[/\\]')).last.replaceFirst(RegExp(r'\.\w+$'), '');

Future<List<BroughtList>> _one(Uint8List b, String path) async {
  final end = path.toLowerCase().split('.').last, name = _bare(path);
  try {
    if (end == 'csv') return [BroughtList(name, readSavedCsv(utf8.decode(b, allowMalformed: true)), app: 'Google')];
    if (end == 'json' || end == 'geojson') {
      final j = jsonDecode(utf8.decode(b, allowMalformed: true));
      final l = readSavedJson(j, name);
      if (l != null) return [l];
      if (end == 'json' && !(j is Map && j['type'] == 'FeatureCollection')) return const [];
    }
    final layer = await YfLayer.read(data: b, name: name);
    final marks = await layer.marks();
    return [
      BroughtList(layer.name().isEmpty ? name : layer.name(), [
        for (final m in marks)
          if (m.lon != 0 || m.lat != 0) Brought(name: m.name, at: (m.lon, m.lat), note: _plain(m.text), link: m.link),
      ]),
    ];
  } on FormatException {
    return const [];
  } on YfError {
    return const []; // one broken file in a ZIP does not stop the others
  }
}

/// Notes of KML are often pages: only their words.
String _plain(String s) => s
    .replaceAll(RegExp(r'<br\s*/?>|</p>|</div>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<[^>]*>'), '')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();

/// `Saved Places.json`, `Labeled places.json` and `Reviews.json` of Google Takeout. Null when it is none of them.
BroughtList? readSavedJson(Object? j, String name) {
  if (j is! Map || j['features'] is! List) return null;
  final l = <Brought>[];
  var google = false;
  for (final f in (j['features']! as List).whereType<Map>()) {
    final p = f['properties'];
    if (p is! Map) continue;
    final where = p['location'] ?? p['Location'], link = '${p['google_maps_url'] ?? p['Google Maps URL'] ?? ''}';
    final rated = p['five_star_rating_published'] ?? p['rating'];
    final labeled = name.toLowerCase().contains('label') && p['name'] != null && p['address'] != null;
    if (where is! Map && link.isEmpty && !labeled) continue;
    google = true;
    final w = where is Map ? where : const <Object?, Object?>{};
    final title = '${w['name'] ?? w['Business Name'] ?? p['name'] ?? p['Title'] ?? ''}';
    final address = '${w['address'] ?? w['Address'] ?? p['address'] ?? ''}'.replaceAll('\n', ', ');
    Point? at;
    var about = false;
    if ((f['geometry'] as Map?)?['coordinates'] case final List c when c.length > 1 && c[0] is num && c[1] is num) {
      at = ((c[0] as num).toDouble(), (c[1] as num).toDouble());
    }
    if (at == null || at == (0.0, 0.0)) {
      if (whereIn(link) case (final p, final exact)?) (at, about) = (p, !exact);
    }
    if (at == (0.0, 0.0)) at = null;
    if (title.isEmpty && address.isEmpty && at == null) continue;
    final low = title.trim().toLowerCase();
    l.add(
      Brought(
        name: title.isEmpty ? address.split(',').first : title,
        at: at,
        about: about,
        address: address,
        link: link,
        note: '${p['review_text_published'] ?? p['Comment'] ?? p['comment'] ?? ''}'.trim(),
        rating: rated is num ? rated.toInt().clamp(0, 5) : 0,
        role: labeled && (low == 'home' || low == 'work') ? low : '',
      ),
    );
  }
  return google ? BroughtList(name, l, app: 'Google') : null;
}

/// A list of Takeout: `Title,Note,URL,Tags,Comment`, with a few lines about the list before that in some.
List<Brought> readSavedCsv(String text) {
  final rows = _rows(text.replaceFirst('\uFEFF', ''));
  final head = rows.indexWhere((r) => r.contains('URL') && r.any((c) => c == 'Title' || c == 'Name'));
  if (head < 0) return const [];
  int col(String n) => rows[head].indexOf(n);
  final title = math.max(col('Title'), col('Name')), url = col('URL'), note = col('Note'), comment = col('Comment');
  final out = <Brought>[];
  for (final r in rows.skip(head + 1)) {
    String at(int i) => i >= 0 && i < r.length ? r[i].trim() : '';
    if (at(title).isEmpty && at(url).isEmpty) continue;
    final where = whereIn(at(url));
    final named = RegExp(r'/place/([^/]+)').firstMatch(at(url))?[1];
    out.add(
      Brought(
        name: at(title).isNotEmpty || named == null ? at(title) : Uri.decodeQueryComponent(named),
        at: where?.$1,
        about: where != null && !where.$2,
        link: at(url),
        note: [at(note), at(comment)].where((x) => x.isNotEmpty).join('\n'),
      ),
    );
  }
  return out;
}

/// A CSV with quotes and lines inside of them.
List<List<String>> _rows(String s) {
  final out = <List<String>>[], b = StringBuffer();
  var row = <String>[], quoted = false;
  void cell() {
    row.add(b.toString());
    b.clear();
  }

  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (quoted) {
      if (c != '"') {
        b.write(c);
      } else if (i + 1 < s.length && s[i + 1] == '"') {
        b.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"') {
      quoted = true;
    } else if (c == ',') {
      cell();
    } else if (c == '\n') {
      cell();
      if (row.any((x) => x.trim().isNotEmpty)) out.add(row);
      row = [];
    } else if (c != '\r') {
      b.write(c);
    }
  }
  cell();
  if (row.any((x) => x.trim().isNotEmpty)) out.add(row);
  return out;
}
