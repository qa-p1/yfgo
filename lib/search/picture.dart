import '../core/bridge/api/codes.dart';
import '../core/bridge/api/search.dart';
import '../core/bridge/api/stop.dart';
import '../core/point.dart';
import '../core/spot.dart';

/// What a text says: places in it, and when to be there.
class FoundInText {
  const FoundInText(this.places, {this.hour});
  final List<Spot> places;

  /// "5 pm" as written.
  final String? hour;
}

/// The parts of a text that can be a place or an address, the likely ones first.
List<String> partsOf(String text) {
  final out = <String>{};
  final lead = RegExp(
    r"^(?:let'?s\s+)?(?:meet(?:ing)?|see you|dinner|lunch|party|address|venue|location|where|we are|i am|i'm|come)?\s*(?:me|us|you)?\s*(?::|at|in|near|to|@)?\s+",
    caseSensitive: false,
  );
  for (final line in text.split(RegExp(r'[\n\r]+'))) {
    final l = line.replaceAll(RegExp(r'[“”"*_•|]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (l.length < 3) continue;
    final whole = l.replaceFirst(_hour, '').replaceAll(RegExp(r'[,;.\s]+$'), '');
    if (whole.contains(',') || RegExp(r'\d').hasMatch(whole)) out.add(whole);
    for (final p in whole.split(RegExp(r'\s*[,;]\s*|\s+(?:at|@)\s+', caseSensitive: false))) {
      final q = ' $p'.replaceFirst(lead, ' ').trim();
      for (final x in [q, p.trim()]) {
        if (x.length > 2 && x.split(' ').length < 9 && RegExp(r'\p{L}{2}', unicode: true).hasMatch(x)) out.add(x);
      }
    }
  }
  return out.take(24).toList();
}

final _hour = RegExp(
  r'\b(?:[01]?\d|2[0-3])(?:[:.][0-5]\d)?\s*(?:am|pm|uhr|h)\b|\b(?:[01]?\d|2[0-3]):[0-5]\d\b',
  caseSensitive: false,
);

/// Looks for all parts of a text in the index and gives the best places.
Future<FoundInText> findInText(String text, YfIndex index, Point near, YfAsk Function(String words) ask) async {
  final hour = _hour.firstMatch(text)?[0];
  final link = yfReadLink(text: text);
  if (link?.at != null) return FoundInText([Spot(at: link!.at!, name: link.text, source: 'link')], hour: hour);
  final pair = RegExp(r'-?\d{1,3}\.\d{3,}\s*[,;/ ]\s*-?\d{1,3}\.\d{3,}').firstMatch(text)?[0];
  for (final p in [?pair, ...text.split(RegExp(r'\s*[\n,]\s*'))]) {
    final at = p.length > 5 ? yfReadCode(text: p, nearLon: near.$1, nearLat: near.$2) : null;
    if (at != null) return FoundInText([Spot(at: at, source: 'link')], hour: hour);
  }
  final best = <int, (double, Spot)>{};
  for (final p in partsOf(text)) {
    final a = await index.find(ask: ask(p), stop: YfStop());
    for (final (i, h) in [?a.lead, ...a.near.take(3)].indexed) {
      // A place counts when what was written is its name or the start of it, and a long name counts more than a short one.
      final part = (p.length / h.place.name.length).clamp(0, 1), area = h.place.group == 'area' ? 0.3 : 0.0;
      // A street beside the name of a place says where it is, and is not the place itself.
      final s = h.why.words * (0.8 + 0.2 * part) + p.length / 200 - area;
      if (h.why.words < 0.8 || (p.length < 5 && h.why.words < 1) || (h.why.words < 0.9 && part < 0.25)) continue;
      final old = best[h.place.id];
      if (old == null || s - i * 0.03 > old.$1) best[h.place.id] = (s - i * 0.03, Spot.of(h.place));
    }
  }
  final l = best.values.toList()..sort((a, b) => b.$1.compareTo(a.$1));
  return FoundInText([for (final x in l.take(6)) x.$2], hour: hour);
}
