import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/log.dart';
import 'regions.dart';
import 'wiki.dart';

/// Stories that were saved with regions: `stories.db` is one line of JSON for each item of Wikidata:
/// `{"q":"Q1","en":{…},"hi":{…},"photos":[…]}`.
class Stories {
  const Stories(this._by);
  final Map<String, Map<String, Object?>> _by;

  Map<String, Object?>? of(String q, String language) {
    final s = _by[q];
    return ((s?[language] ?? s?['en']) as Map?)?.cast<String, Object?>();
  }

  /// Its saved pictures. The bytes come through the client, which finds them in the region.
  List<Photo> photos(String q) => [
    for (final p in _by[q]?['photos'] as List? ?? const [])
      if (p is Map) Photo.fromJson(p.cast<String, Object?>()),
  ];

  int get count => _by.length;

  static Future<Stories> read(Iterable<String> files) async {
    final out = <String, Map<String, Object?>>{};
    for (final f in files) {
      try {
        await for (final l in File(f).openRead().transform(utf8.decoder).transform(const LineSplitter())) {
          if (l.isEmpty) continue;
          final j = (jsonDecode(l) as Map).cast<String, Object?>();
          out['${j['q']}'] = j;
        }
      } on Object catch (e) {
        Log.warn('stories', e);
      }
    }
    return Stories(out);
  }
}

final storiesProvider = FutureProvider<Stories>((ref) {
  final regions = ref.watch(regionsProvider);
  return Stories.read([
    for (final r in regions)
      if (r.parts.containsKey(Part.stories)) r.file(Part.stories),
  ]);
});
