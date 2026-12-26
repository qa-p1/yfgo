import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/net/client.dart';
import '../core/spot.dart';
import '../core/sure.dart';
import '../core/words/words.dart';
import '../map/kinds.dart';
import '../world/stories.dart';
import '../world/wiki.dart';

export '../world/wiki.dart';

/// The languages in which a story is looked for: the person's, English, and that of the place.
List<String> storyLanguages(Spot s) => {Words.language, 'en', if (_wikipedia(s) case (final l, _)?) l}.toList();

(String, String)? _wikipedia(Spot s) {
  final t = s.about?.more.where((m) => m.$1 == 'wikipedia').firstOrNull?.$2;
  if (t == null || !RegExp(r'^[a-z-]{2,12}:.').hasMatch(t)) return null;
  final i = t.indexOf(':');
  return (t.substring(0, i), t.substring(i + 1));
}

/// Everything from Wikimedia for a place: the story, and the main picture first.
class AboutWiki {
  const AboutWiki({this.story, this.photo});
  final Story? story;
  final String? photo;
}

final storyProvider = FutureProvider.autoDispose.family<AboutWiki, Spot>((ref, spot) async {
  final q = spot.about?.wikidata ?? '', own = _wikipedia(spot);
  if (q.isEmpty && own == null) return const AboutWiki();
  // A story that was saved with a region is there at once and without internet.
  final kept = await ref.sure(storiesProvider.future).then((s) => s.of(q, Words.language));
  if (kept != null) return AboutWiki(story: Story.fromJson(kept));
  final wiki = Wiki(ref.watch(clientProvider));
  var links = <String, String>{?own?.$1: ?own?.$2};
  String? photo;
  if (RegExp(r'^Q\d+$').hasMatch(q)) {
    final (l, p) = await wiki.item(q, storyLanguages(spot));
    links = {...links, ...l};
    photo = p;
  }
  for (final l in [Words.language, 'en', ...links.keys]) {
    final title = links[l];
    if (title == null) continue;
    final s = await wiki.summary(l, title);
    if (s != null) return AboutWiki(story: s, photo: photo);
  }
  return AboutWiki(photo: photo);
});

/// Whether a photo that was taken right there is one of the place. Around a sight or in a park it is. Around a shop it may be
/// of anybody who walked by, so its title must have more than half of the words of the name, those of the street aside.
bool shows(Spot s, String title) {
  const open = {'sight', 'park', 'nature', 'faith', 'area'};
  if (s.kind != 'house' && open.contains(Kinds.of(s.kind).group)) return true;
  Set<String> parts(String t) =>
      t.toLowerCase().split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).where((w) => w.length > 2).toSet();
  final name = parts(s.title).difference(parts(s.area)), has = parts(title);
  return name.isNotEmpty && name.where(has.contains).length * 2 > name.length;
}

/// Photos of a place from Commons: the one of its item, those of its category, then those taken right there.
final photosProvider = FutureProvider.autoDispose.family<List<Photo>, Spot>((ref, spot) async {
  final own = (await ref.sure(storiesProvider.future)).photos(spot.about?.wikidata ?? '');
  if (own.isNotEmpty) return own;
  final wiki = Wiki(ref.watch(clientProvider));
  final more = {for (final (k, v) in spot.about?.more ?? const <(String, String)>[]) k: v};
  final main = (await ref.watch(storyProvider(spot).future).catchError((_) => const AboutWiki())).photo;
  final cat = more['wikimedia_commons'] ?? '';
  final lists = [
    await wiki.files([?main, if (cat.startsWith('File:')) cat]),
    if (cat.startsWith('Category:')) await wiki.category(cat),
    [
      for (final x in await wiki.around(spot.at))
        if (shows(spot, x.title)) x,
    ],
  ];
  final seen = <String>{};
  return [
    for (final l in lists)
      for (final p in l)
        if (seen.add(p.small)) p,
  ];
});
