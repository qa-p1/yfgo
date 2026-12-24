import '../core/errors.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/words/words.dart';

/// The story of a place from Wikipedia.
class Story {
  const Story({required this.title, required this.text, required this.language, this.link = '', this.from});
  final String title;

  /// The first sentences.
  final String text;
  final String language, link;

  /// When it was loaded, Unix seconds.
  final int? from;
  Map<String, Object?> toJson() => {'t': title, 's': text, 'l': language, 'u': link, 'f': from};
  factory Story.fromJson(Map<String, Object?> j) =>
      Story(title: '${j['t']}', text: '${j['s']}', language: '${j['l']}', link: '${j['u']}', from: j['f'] as int?);

  /// Two sentences, for the card.
  String get short {
    final m = RegExp(r'^.*?[.!?।。](?:\s+[^.!?।。]*[.!?।。])?(?=\s|$)', dotAll: true).firstMatch(text);
    final s = m?[0] ?? text;
    return s.length > 420 ? '${s.substring(0, 400).trimRight()}…' : s;
  }
}

/// A picture with who made it and what may be done with it.
class Photo {
  const Photo({
    required this.small,
    required this.large,
    required this.author,
    required this.licence,
    this.page = '',
    this.date = '',
    this.title = '',
  });
  factory Photo.fromJson(Map<String, Object?> j) => Photo(
    small: '${j['small']}',
    large: '${j['large'] ?? j['small']}',
    author: '${j['author']}',
    licence: '${j['licence']}',
    page: '${j['page'] ?? ''}',
    date: '${j['date'] ?? ''}',
    title: '${j['title'] ?? ''}',
  );
  final String small, large, author, licence, page, date, title;
  Map<String, Object?> toJson() => {
    'small': small, 'large': large, 'author': author, 'licence': licence, 'page': page, 'date': date, 'title': title, //
  };
}

/// Wikidata, Wikipedia and Commons. All answers are read by plain functions, so they are tested with recorded ones.
class Wiki {
  const Wiki(this.client);
  final YfClient client;
  static const _month = Duration(days: 30);

  static Uri _api(String host, Map<String, String> q) =>
      Uri.https(host, '/w/api.php', {'format': 'json', 'formatversion': '2', ...q});

  /// The articles and the main picture of an item: language and title, and the name of a file.
  Future<(Map<String, String>, String?)> item(String q, List<String> languages) async {
    final a = await client.get(
      _api('www.wikidata.org', {
        'action': 'wbgetentities',
        'ids': q,
        'props': 'sitelinks|claims',
        'sitefilter': [for (final l in languages) '${l}wiki'].join('|'),
      }),
      why: Why.story,
      keep: _month,
    );
    return a.status == 200 ? readItem(a.json, q) : (const <String, String>{}, null);
  }

  static (Map<String, String>, String?) readItem(Object? json, String q) {
    final e = _in(json, 'entities')?[q];
    if (e is! Map) return (const {}, null);
    final links = <String, String>{};
    final s = e['sitelinks'];
    if (s is Map) {
      for (final x in s.entries) {
        final k = '${x.key}';
        if (k.endsWith('wiki') && x.value is Map) links[k.substring(0, k.length - 4)] = '${(x.value as Map)['title']}';
      }
    }
    final c = e['claims'], p = c is Map ? c['P18'] : null;
    final main = p is List && p.isNotEmpty ? (p.first as Map)['mainsnak'] : null;
    final v = main is Map ? main['datavalue'] : null;
    return (links, v is Map && v['value'] is String ? v['value'] as String : null);
  }

  /// Articles about places around a point: title and place. Asked for a square of about a kilometre and not for the exact place.
  Future<List<(String, Point)>> articles(String language, Point at) async {
    final lat = (at.$2 * 100).round() / 100, lon = (at.$1 * 100).round() / 100;
    final a = await client.get(
      _api('$language.wikipedia.org', {
        'action': 'query',
        'list': 'geosearch',
        'gscoord': '$lat|$lon',
        'gsradius': '2000',
        'gslimit': '200',
      }),
      why: Why.story,
      keep: _month,
    );
    final l = _in(a.status == 200 ? a.json : null, 'query')?['geosearch'];
    return [
      for (final x in l is List ? l : const [])
        if (x is Map && x['lat'] is num && x['lon'] is num && x['title'] is String)
          (x['title'] as String, ((x['lon'] as num).toDouble(), (x['lat'] as num).toDouble())),
    ];
  }

  Future<Story?> summary(String language, String title) async {
    final a = await client.get(
      Uri.parse(
        'https://$language.wikipedia.org/api/rest_v1/page/summary/${Uri.encodeComponent(title.replaceAll(' ', '_'))}',
      ),
      why: Why.story,
      keep: _month,
    );
    return a.status == 200 ? readSummary(a.json, language, a.from) : null;
  }

  static Story? readSummary(Object? json, String language, int? from) {
    if (json is! Map || json['type'] == 'disambiguation') return null;
    final text = '${json['extract'] ?? ''}'.trim();
    if (text.isEmpty) return null;
    final u = ((json['content_urls'] as Map?)?['mobile'] as Map?)?['page'];
    return Story(title: '${json['title']}', text: text, language: language, link: '${u ?? ''}', from: from);
  }

  /// The whole article as plain text, with `== Titles ==`.
  Future<String> article(String language, String title) async {
    final a = await client.get(
      _api('$language.wikipedia.org', {
        'action': 'query',
        'prop': 'extracts',
        'explaintext': '1',
        'redirects': '1',
        'titles': title,
      }),
      why: Why.story,
      keep: _month,
    );
    final p = _in(a.status == 200 ? a.json : null, 'query')?['pages'];
    final t = p is! List || p.isEmpty ? '' : '${(p.first as Map)['extract'] ?? ''}';
    if (t.isEmpty) throw AppFailure('story', w('The article did not come.'));
    return t;
  }

  static const _info = {
    'prop': 'imageinfo',
    'iiprop': 'url|extmetadata|mime',
    'iiurlwidth': '640',
    'iiextmetadatafilter': 'Artist|LicenseShortName|DateTimeOriginal|ObjectName',
  };

  Future<List<Photo>> files(List<String> names) async {
    if (names.isEmpty) return const [];
    final a = await client.get(
      _api('commons.wikimedia.org', {
        'action': 'query',
        'titles': [for (final n in names) n.startsWith('File:') ? n : 'File:$n'].join('|'),
        ..._info,
      }),
      why: Why.picture,
      keep: _month,
    );
    return a.status == 200 ? readPhotos(a.json) : const [];
  }

  Future<List<Photo>> around(Point at, {int metres = 90}) async {
    final a = await client.get(
      _api('commons.wikimedia.org', {
        'action': 'query',
        'generator': 'geosearch',
        'ggscoord': '${at.$2.toStringAsFixed(5)}|${at.$1.toStringAsFixed(5)}',
        'ggsradius': '$metres',
        'ggsnamespace': '6',
        'ggslimit': '16',
        ..._info,
      }),
      why: Why.picture,
      keep: _month,
    );
    return a.status == 200 ? readPhotos(a.json) : const [];
  }

  /// Files of a category, for `wikimedia_commons=Category:…`.
  Future<List<Photo>> category(String name) async {
    final a = await client.get(
      _api('commons.wikimedia.org', {
        'action': 'query',
        'generator': 'categorymembers',
        'gcmtitle': name,
        'gcmtype': 'file',
        'gcmlimit': '16',
        ..._info,
      }),
      why: Why.picture,
      keep: _month,
    );
    return a.status == 200 ? readPhotos(a.json) : const [];
  }

  static List<Photo> readPhotos(Object? json) {
    final p = _in(json, 'query')?['pages'];
    if (p is! List) return const [];
    final out = <Photo>[];
    for (final f in p.whereType<Map>()) {
      final i = (f['imageinfo'] as List?)?.firstOrNull;
      if (i is! Map || !'${i['mime']}'.startsWith('image/') || '${i['mime']}'.contains('svg')) continue;
      final m = i['extmetadata'] as Map? ?? const {};
      String v(String k) => plainText('${(m[k] as Map?)?['value'] ?? ''}');
      final small = '${i['thumburl'] ?? i['url'] ?? ''}', licence = v('LicenseShortName');
      // A picture of which nobody says what may be done with it is not shown.
      if (small.isEmpty || licence.isEmpty) continue;
      out.add(
        Photo(
          small: small,
          large: small.replaceFirst(RegExp(r'/640px-'), '/1280px-'),
          author: v('Artist').isEmpty ? w('Unknown') : v('Artist'),
          licence: licence,
          page: '${i['descriptionurl'] ?? ''}',
          date: v('DateTimeOriginal'),
          title: '${f['title'] ?? ''}'.replaceFirst('File:', '').replaceFirst(RegExp(r'\.\w+$'), ''),
        ),
      );
    }
    return out;
  }
}

Map? _in(Object? json, String key) => json is Map && json[key] is Map ? json[key] as Map : null;

/// Text without tags and signs of HTML.
String plainText(String html) => html
    .replaceAll(RegExp(r'<[^>]*>'), ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#039;', "'")
    .replaceAll('&nbsp;', ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// For the files of a region: the story of an item as JSON in each of [languages] that has one, and its picture.
Future<Map<String, Object?>?> storyOf(YfClient client, String q, Set<String> languages, {bool photos = true}) async {
  final wiki = Wiki(client);
  final (links, photo) = await wiki.item(q, languages.toList());
  final out = <String, Object?>{'q': q};
  for (final l in languages) {
    final t = links[l];
    final s = t == null ? null : await wiki.summary(l, t);
    if (s != null) out[l] = s.toJson();
  }
  if (photo != null && photos)
    out['photos'] = [
      for (final p in await wiki.files([photo])) p.toJson(),
    ];
  return out.length > 1 ? out : null;
}
