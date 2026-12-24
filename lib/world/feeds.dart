import '../core/bridge/api/search.dart';
import '../core/net/client.dart';

/// The list of published timetables of the Mobility Database (CC0), with where each one is good for.
final feedsAddress = Uri.parse('https://files.mobilitydatabase.org/feeds_v2.csv');

/// One published timetable (GTFS).
class Feed {
  const Feed({
    required this.id,
    required this.name,
    required this.at,
    required this.box,
    this.licence = '',
    this.size = 0,
  });
  final String id, name, licence;
  final Uri at;
  final YfBounds box;
  final int size;

  double get area => (box.east - box.west).abs() * (box.north - box.south).abs();
}

/// The feeds that touch a box, small ones first: a city's own file before one for a whole country. No more than [most], and
/// none for half a continent when a city is asked for.
Future<List<Feed>> feedsIn(YfClient client, YfBounds box, {Why why = Why.offline, int most = 6}) async {
  final a = await client.get(feedsAddress, why: why, keep: const Duration(days: 14));
  if (a.status != 200) return const [];
  final own = (box.east - box.west).abs() * (box.north - box.south).abs();
  final l = [
    for (final f in readFeeds(a.text))
      if (f.box.west <= box.east && f.box.east >= box.west && f.box.south <= box.north && f.box.north >= box.south)
        if (f.area < own * 400 + 4) f,
  ]..sort((a, b) => a.area.compareTo(b.area));
  return l.take(most).toList();
}

/// Reads the list. Columns are found by their names, so new ones do no harm.
List<Feed> readFeeds(String csv) {
  final rows = csvRows(csv);
  if (rows.isEmpty) return const [];
  final head = rows.first;
  int col(String n) => head.indexOf(n);
  final id = col('id'), type = col('data_type'), name = col('provider'), at = col('urls.latest');
  final licence = col('urls.license'), status = col('status'), key = col('urls.authentication_type');
  final box = [
    for (final n in const ['minimum_longitude', 'minimum_latitude', 'maximum_longitude', 'maximum_latitude'])
      col('location.bounding_box.$n'),
  ];
  if (id < 0 || at < 0 || box.contains(-1)) return const [];
  final out = <Feed>[];
  for (final r in rows.skip(1)) {
    String v(int i) => i >= 0 && i < r.length ? r[i].trim() : '';
    if (type >= 0 && v(type) != 'gtfs') continue;
    if (const {'deprecated', 'inactive'}.contains(v(status))) continue;
    if (!const {'', '0'}.contains(v(key))) continue; // needs a key of its own
    final b = [for (final i in box) double.tryParse(v(i))];
    final u = Uri.tryParse(v(at));
    if (u == null || u.scheme != 'https' || b.contains(null)) continue;
    out.add(
      Feed(
        id: v(id).replaceAll(RegExp(r'[^\w-]'), '_'),
        name: v(name),
        at: u,
        licence: v(licence),
        box: YfBounds(west: b[0]!, south: b[1]!, east: b[2]!, north: b[3]!),
      ),
    );
  }
  return out;
}

/// Rows of a table with commas, with quotes where a value has commas or lines in it.
List<List<String>> csvRows(String text) {
  final rows = <List<String>>[], row = <String>[], v = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c != '"') {
        v.write(c);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        v.write(c);
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"') {
      quoted = true;
    } else if (c == ',' || c == '\n') {
      row.add(v.toString());
      v.clear();
      if (c == '\n') {
        rows.add([...row]);
        row.clear();
      }
    } else if (c != '\r') {
      v.write(c);
    }
  }
  if (v.isNotEmpty || row.isNotEmpty) rows.add([...row, v.toString()]);
  return rows;
}
