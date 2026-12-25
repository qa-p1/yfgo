/// Opening hours out of the words on a sign, in the way OpenStreetMap writes them: `Mo-Fr 09:00-18:00; Su off`.
/// Null when no hours are in it. What is not sure is left out, and the person checks the result before it counts.
String? hoursFromWords(String text) {
  final t = ' ${text.toLowerCase()} '
      .replaceAll(RegExp('[\u2010-\u2015~]'), '-')
      .replaceAll(RegExp(r'\s+(?:to|till|until|bis|à|al?|se)\s+'), '-')
      .replaceAll(RegExp(r'\bnoon\b'), '12:00 pm')
      .replaceAll(RegExp(r'\bmidnight\b'), '12:00 am')
      .replaceAllMapped(RegExp(r'([ap])\s*\.?\s*m\b\.?'), (m) => '${m[1]}m');
  if (RegExp(r'24\s*[x×/*]\s*7|24\s*(?:hours|hrs|h\b|std)|round the clock|open always').hasMatch(t)) {
    if (!_times.hasMatch(t)) return '24/7';
  }
  // One rule for each stretch of days, in the order of the sign. Hours without days are for every day.
  final rules = <({List<int> days, String hours})>[];
  final marks = [
    for (final m in _days.allMatches(t)) (m.start, m.end, _daysOf(m)),
    for (final m in _all.allMatches(t)) (m.start, m.end, const [0, 1, 2, 3, 4, 5, 6]),
    for (final m in _week.allMatches(t)) (m.start, m.end, m[0]!.contains('end') ? const [5, 6] : const [0, 1, 2, 3, 4]),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  String? hours(String part) {
    final l = [for (final m in _times.allMatches(part)) ?_span(m)];
    if (l.isNotEmpty) return l.join(',');
    return RegExp(r'\b(?:closed|off|holiday|geschlossen|fermé|cerrado|band)\b|बंद').hasMatch(part) ? 'off' : null;
  }

  if (marks.isEmpty) {
    final h = hours(t);
    return h == null || h == 'off' ? null : h;
  }
  // "10-8 pm, Sunday closed": what stands before the first day is for all the others.
  var first = hours(t.substring(0, marks.first.$1));
  // "Closed on Sunday" reads the other way round.
  var i = 0;
  while (i < marks.length) {
    final days = {...marks[i].$3};
    var j = i;
    // Days that only a comma or "and" keeps apart belong together.
    while (j + 1 < marks.length &&
        RegExp(r'^[\s,&/+]*(?:and|und|et|y|aur)?[\s,&/+]*$').hasMatch(t.substring(marks[j].$2, marks[j + 1].$1))) {
      j++;
      days.addAll(marks[j].$3);
    }
    final end = j + 1 < marks.length ? marks[j + 1].$1 : t.length;
    final before = t.substring(i == 0 ? 0 : marks[i - 1].$2, marks[i].$1);
    var h = hours(t.substring(marks[j].$2, end));
    if (RegExp(r'(?:closed|off|holiday)\s*(?:on|:|-)?\s*$').hasMatch(before)) {
      // The hours after it are for the other days.
      if (h != 'off' && (first == null || first == 'off')) first = h;
      h = 'off';
    }
    if (h != null) rules.add((days: days.toList()..sort(), hours: h));
    i = j + 1;
  }
  final out = <String>[
    if (first != null && first != 'off') first,
    for (final r in rules) '${_short(r.days)} ${r.hours}'.trim(),
  ];
  if (out.isEmpty || out.every((x) => x.endsWith('off'))) return null;
  return out.toSet().join('; ');
}

const _names = ['mo', 'tu', 'we', 'th', 'fr', 'sa', 'su'];
const _day =
    r'(?:mon(?:day)?s?|tue(?:s(?:day)?)?s?|wed(?:nes(?:day)?)?s?|thu(?:r(?:s(?:day)?)?)?s?|fri(?:day)?s?|sat(?:ur(?:day)?)?s?|sun(?:day)?s?|(?:mo|tu|we|th|fr|sa|su)(?=\s*-|\W*\d))\.?';
final _days = RegExp('\\b($_day)(?:\\s*-\\s*($_day))?(?![a-z])');
final _all = RegExp(r'\b(?:daily|every\s*day|all\s*days?|7\s*days(?:\s*a\s*week)?)\b');
final _week = RegExp(r'\b(?:week\s*days?|week\s*ends?)\b');

/// "9:30 am - 8 pm", "09.00-17.00", "10-8 pm". Two bare numbers alone are no hours: "5-10" may be a house.
final _times = RegExp(
  r'(?<![\d.:])(\d{1,2})(?:\s*[:.h]\s*(\d{2}))?\s*(am|pm)?\s*(?:hrs|h|uhr)?\s*-\s*(\d{1,2})(?:\s*[:.h]\s*(\d{2}))?\s*(am|pm)?(?![\d:])',
);

List<int> _daysOf(RegExpMatch m) {
  final a = _names.indexOf(m[1]!.substring(0, 2)), b = m[2] == null ? a : _names.indexOf(m[2]!.substring(0, 2));
  return [for (var i = 0; i <= (b - a) % 7; i++) (a + i) % 7];
}

String? _span(RegExpMatch m) {
  final half = m[3] ?? m[6];
  if (half == null && m[2] == null && m[5] == null) return null;
  int? minutes(String h, String? min, String? half) {
    var x = int.parse(h);
    final y = int.parse(min ?? '0');
    if (y > 59 || x > 24 || (half != null && x > 12)) return null;
    if (half == 'pm' && x < 12) x += 12;
    if (half == 'am' && x == 12) x = 0;
    return x * 60 + y;
  }

  var a = minutes(m[1]!, m[2], m[3]), b = minutes(m[4]!, m[5], m[6]);
  if (a == null || b == null) return null;
  // "10-8 pm" opens in the morning, "6-11 pm" in the evening.
  if (m[3] == null && m[6] == 'pm' && int.parse(m[1]!) < 12) {
    final late = a + 720;
    if (int.parse(m[1]!) < int.parse(m[4]!) && int.parse(m[4]!) != 12) a = late;
  }
  // "9:30-6:30" without a half of the day: shops do not close before they open.
  if (half == null && b < a && b < 720 && a < 720) b += 720;
  if (a == b) return null;
  if (b == 0) b = 1440;
  String two(int x) => '${(x ~/ 60).toString().padLeft(2, '0')}:${(x % 60).toString().padLeft(2, '0')}';
  return '${two(a)}-${two(b)}';
}

/// `Mo-Fr,Su`, and nothing for all seven.
String _short(List<int> days) {
  if (days.length == 7) return '';
  const say = ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];
  final out = <String>[];
  for (var i = 0; i < days.length;) {
    var j = i;
    while (j + 1 < days.length && days[j + 1] == days[j] + 1) {
      j++;
    }
    out.add(
      j == i ? say[days[i]] : (j == i + 1 ? '${say[days[i]]},${say[days[j]]}' : '${say[days[i]]}-${say[days[j]]}'),
    );
    i = j + 1;
  }
  return out.join(',');
}
