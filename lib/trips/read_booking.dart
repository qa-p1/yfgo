/// What stands in a booking, as far as it could be read. The person sees it before it is kept, and corrects what is wrong.
class ReadBooking {
  const ReadBooking({
    required this.kind,
    this.title = '',
    this.from = '',
    this.to = '',
    this.start,
    this.end,
    this.code = '',
    this.seat = '',
    this.address = '',
  });

  /// `flight`, `train`, `bus`, `hotel`, `car` or `event`.
  final String kind;

  /// `AI 101`, or the name of the hotel or the event.
  final String title;
  final String from, to, code, seat, address;

  /// Days since 1970 and minutes of the day, in the time of the place. A minute of -1: only the day is known.
  final (int, int)? start, end;

  @override
  String toString() => '$kind "$title" $from>$to $start $end code=$code seat=$seat at=$address';
}

const _months = <String, int>{
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'sept': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12, //
  'january': 1,
  'february': 2,
  'march': 3,
  'april': 4,
  'june': 6,
  'july': 7,
  'august': 8,
  'september': 9,
  'october': 10, //
  'november': 11,
  'december': 12,
  'januar': 1,
  'februar': 2,
  'märz': 3,
  'mai': 5,
  'juni': 6,
  'juli': 7,
  'okt': 10,
  'oktober': 10, //
  'dez': 12,
  'dezember': 12,
  'janvier': 1,
  'février': 2,
  'mars': 3,
  'avril': 4,
  'juin': 6,
  'juillet': 7,
  'août': 8,
  'septembre': 9, //
  'octobre': 10,
  'novembre': 11,
  'décembre': 12,
  'enero': 1,
  'febrero': 2,
  'marzo': 3,
  'abril': 4,
  'mayo': 5,
  'junio': 6,
  'julio': 7, //
  'agosto': 8,
  'septiembre': 9,
  'octubre': 10,
  'noviembre': 11,
  'diciembre': 12,
  'gennaio': 1,
  'febbraio': 2,
  'aprile': 4, //
  'maggio': 5,
  'giugno': 6,
  'luglio': 7,
  'settembre': 9,
  'ottobre': 10,
  'dicembre': 12,
  'janeiro': 1,
  'fevereiro': 2,
  'março': 3, //
  'maio': 5, 'junho': 6, 'julho': 7, 'setembro': 9, 'outubro': 10, 'novembro': 11, 'dezembro': 12,
};

/// A day or a time that stands somewhere in a text.
class _Found {
  const _Found(this.at, this.end, this.value);
  final int at, end, value;
}

int _day(int y, int m, int d) => DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 86400000;

/// All dates of a text. A date without a year is the next one after [today].
List<_Found> _dates(String t, int today) {
  final out = <_Found>[];
  int? make(int? y, int m, int d) {
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    if (y != null) {
      final year = y < 100 ? 2000 + y : y;
      return year < 2000 || year > 2100 ? null : _day(year, m, d);
    }
    final now = DateTime.fromMillisecondsSinceEpoch(today * 86400000, isUtc: true);
    final this_ = _day(now.year, m, d);
    return this_ < today - 60 ? _day(now.year + 1, m, d) : this_;
  }

  void add(Match m, int? v) {
    if (v != null && out.every((f) => m.end <= f.at || m.start >= f.end)) out.add(_Found(m.start, m.end, v));
  }

  final month = _months.keys.toList()..sort((a, b) => b.length.compareTo(a.length));
  final names = month.join('|');
  // 2026-12-25 and 20261225T
  for (final m in RegExp(r'\b(20\d\d)-(\d\d)-(\d\d)').allMatches(t)) {
    add(m, make(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!)));
  }
  // 25 Dec 2026, 25-Dec-26, 25. Dezember 2026, 25 de diciembre de 2026
  for (final m in RegExp(
    '\\b(\\d{1,2})(?:st|nd|rd|th|er)?[ .,/-]*(?:de |of )?($names)\\b\\.?(?:[ ,./\'-]*(?:de )?(20\\d\\d|\\d\\d)(?![:.\\d]|h\\d))?',
    caseSensitive: false,
    unicode: true,
  ).allMatches(t)) {
    add(m, make(m[3] == null ? null : int.parse(m[3]!), _months[m[2]!.toLowerCase()]!, int.parse(m[1]!)));
  }
  // Dec 25, 2026
  for (final m in RegExp(
    '\\b($names)\\.? (\\d{1,2})(?:st|nd|rd|th)?\\b(?!:)(?:,? *(20\\d\\d))?',
    caseSensitive: false,
    unicode: true,
  ).allMatches(t)) {
    add(m, make(m[3] == null ? null : int.parse(m[3]!), _months[m[1]!.toLowerCase()]!, int.parse(m[2]!)));
  }
  // 25/12/2026 and 25.12.2026. Only in America is it the month first, which shows when the second number is no month.
  for (final m in RegExp(r'\b(\d{1,2})[/.-](\d{1,2})[/.-](20\d\d|\d\d)\b').allMatches(t)) {
    final a = int.parse(m[1]!), b = int.parse(m[2]!), y = int.parse(m[3]!);
    add(m, b > 12 ? make(y, a, b) : make(y, b, a));
  }
  return out..sort((a, b) => a.at.compareTo(b.at));
}

/// All times of a text, as minutes of the day.
List<_Found> _times(String t) => [
  for (final m in RegExp(
    r'(?<![\d:.,])([01]?\d|2[0-3])[:h.]([0-5]\d)(?::[0-5]\d)?(?![\d%])(?: *([ap]\.?m\b\.?))?',
    caseSensitive: false,
  ).allMatches(t))
    if (!(m[0]!.contains('.') && !m[0]!.contains(':') && m[3] == null && !_clock(t, m)))
      _Found(m.start, m.end, () {
        var h = int.parse(m[1]!);
        final half = m[3]?.toLowerCase();
        if (half != null && half.startsWith('p') && h < 12) h += 12;
        if (half != null && half.startsWith('a') && h == 12) h = 0;
        return h * 60 + int.parse(m[2]!);
      }()),
  for (final m in RegExp(r'\b(1[0-2]|[1-9])\s*([ap])\.?m\b', caseSensitive: false).allMatches(t))
    if (m.start == 0 || !':.0123456789'.contains(t[m.start - 1]))
      _Found(m.start, m.end, int.parse(m[1]!) % 12 * 60 + (m[2]!.toLowerCase() == 'p' ? 720 : 0)),
]..sort((a, b) => a.at.compareTo(b.at));

/// 18.40 is a time only where the word for it stands beside: else it is a price.
bool _clock(String t, Match m) =>
    RegExp(r'^\s*(uhr|hrs?|h\b)', caseSensitive: false).hasMatch(t.substring(m.end, (m.end + 6).clamp(0, t.length)));

String _after(String t, String words, [String what = r'([^\n]{2,60})']) {
  final m = RegExp(
    '(?:$words)\\s*(?:[:#-]|is\\b|no\\.?|number)*\\s*$what',
    caseSensitive: false,
    unicode: true,
  ).firstMatch(t);
  return m == null ? '' : m[1]!.trim();
}

String _code(String t) {
  for (final m in RegExp(
    r'(?:pnr|booking (?:reference|code|id|number|no)|confirmation (?:number|code|no)|reservation (?:number|code|no)|record locator|'
    r'buchungs(?:nummer|code)|reservierungsnummer|num[ée]ro de r[ée]servation|r[ée]f[ée]rence|localizador|codice prenotazione|'
    r'reference|confirmation)\s*(?:[:#.-]|is|no|number)*\s*([A-Z0-9][A-Z0-9-]{4,17})\b',
    caseSensitive: false,
    unicode: true,
  ).allMatches(t)) {
    final c = m[1]!;
    // A word is no code: a code is written large, or has a number in it.
    if (RegExp(r'\d').hasMatch(c) || c == c.toUpperCase()) return c;
  }
  return '';
}

/// The code that stands in the bars of a boarding pass: IATA resolution 792.
ReadBooking? readBars(String s, int today) {
  final m = RegExp(
    r'^M[1-4](.{20})E?\s?([A-Z0-9]{5,7})\s*([A-Z]{3})([A-Z]{3})([A-Z0-9]{2,3})\s*(\d{1,5})[A-Z]?\s*(\d{3})([A-Z ])(\d{3}[A-Z])',
  ).firstMatch(s);
  if (m == null) return null;
  final now = DateTime.fromMillisecondsSinceEpoch(today * 86400000, isUtc: true);
  int of(int year) => _day(year, 1, 1) + int.parse(m[7]!) - 1;
  // Only the day of the year is in it. It is the one that is nearest to now.
  final near = [of(now.year - 1), of(now.year), of(now.year + 1)]
    ..sort((a, b) => (a - today).abs().compareTo((b - today).abs()));
  return ReadBooking(
    kind: 'flight',
    title: '${m[5]!.trim()} ${int.parse(m[6]!)}',
    from: m[3]!,
    to: m[4]!,
    start: (near.first, -1),
    code: m[2]!.trim(),
    seat: m[9]!.replaceFirst(RegExp('^0+'), ''),
  );
}

/// Reads the words of a booking. [today] in days since 1970 is for dates without a year. Gives nothing when there is no date in it.
List<ReadBooking> readBooking(String text, {required int today}) {
  if (text.trimLeft().startsWith('BEGIN:VCALENDAR')) return _calendar(text);
  final bars = readBars(text.trim(), today);
  if (bars != null) return [bars];
  // Spaces of all kinds are one, lines stay.
  final t = text.replaceAll(RegExp(r'[^\S\n]+'), ' ').replaceAll(RegExp(r' ?\n ?'), '\n');
  final low = t.toLowerCase();
  final dates = _dates(t, today), times = _times(t);
  if (dates.isEmpty) return const [];
  int count(String words) => RegExp(words, unicode: true).allMatches(low).length;
  final hotel = count(
    r'check[- ]?in\b(?! (?:closes|counter|online|desk))|check[- ]?out|nights?\b|guests?\b|hotel|hostel|room\b|anreise|abreise|arriv[ée]e|llegada|entrada',
  );
  final train = count(
    r'\btrain\b|\brail|irctc|coach|platform|\bbahn|\bzug\b|\bice \d|\btgv|sncf|trenitalia|renfe|berth',
  );
  final flight = count(r'\bflight|airline|airways|boarding|terminal|\bgate\b|e-?ticket|baggage|\bflug|\bvol\b|vuelo');
  final bus = count(r'\bbus\b|flixbus|redbus|boarding point|sleeper');
  final car = count(r'pick[- ]?up|drop[- ]?off|rental car|car rental|car hire|mietwagen');
  final event = count(
    r'\bconcert|\bdoors\b|\bvenue\b|\bshow\b|museum|admission|\btour\b|festival|theatre|theater|eintritt',
  );

  final flights = _flights(t, dates, times);
  if (flights.isNotEmpty && flight >= 1) return flights;
  final code = _code(t);
  (int, int)? near(_Found? d) {
    if (d == null) return null;
    // The time that follows its date before the next one does, and is not too far off.
    final next = dates.where((x) => x.at > d.at).firstOrNull?.at ?? t.length;
    final after = times.where((x) => x.at >= d.end && x.at < next && x.at - d.end < 60).firstOrNull;
    final before = times
        .where((x) => x.end <= d.at && d.at - x.end < 14 && !t.substring(x.end, d.at).contains('\n'))
        .lastOrNull;
    // "06:00 28-Dec Arrival: 07:50": the nearer one belongs to it.
    final first = before != null && (after == null || d.at - before.end < after.at - d.end) ? before : after;
    return (d.value, first?.value ?? -1);
  }

  _Found? dateAfter(String words) {
    final m = RegExp(words, caseSensitive: false, unicode: true).firstMatch(t);
    return m == null ? null : dates.where((d) => d.at >= m.start && d.at - m.end < 120).firstOrNull;
  }

  final most = [hotel, train, bus, car, event].reduce((a, b) => a > b ? a : b);
  if (most > 0 && train == most) {
    final no = RegExp(
      r'\b(?:train(?: no\.?| number)?(?: ?/ ?name)?|zug|tren|treno)\s*[:#.-]*\s*(\d{2,5})(?:\s*[/-]?\s*([A-Z][A-Z ]{3,30}))?',
      caseSensitive: false,
    ).firstMatch(t);
    final own = RegExp(r'\b(ICE|IC|EC|RE|TGV|RJX?|EST|AVE|FR|THA)\s?(\d{1,5})\b').firstMatch(t);
    final (from, to) = _ends(t);
    final d = dateAfter(r'depart|abfahrt|d[ée]part|salida|partenza|journey|travel') ?? dates.first;
    final a = dateAfter(r'arriv|ankunft|llegada');
    return [
      ReadBooking(
        kind: 'train',
        title: own != null ? '${own[1]} ${own[2]}' : (no == null ? 'Train' : [no[1], no[2]?.trim()].nonNulls.join(' ')),
        from: from,
        to: to,
        start: near(d),
        end: near(a),
        code: code,
        seat: _after(t, r'seat|coach|berth|sitzplatz|platz', r'([A-Z0-9][A-Z0-9 /,-]{0,14})'),
      ),
    ];
  }
  if (most > 0 && bus == most && bus > hotel) {
    final (from, to) = _ends(t);
    return [
      ReadBooking(
        kind: 'bus',
        title: 'Bus',
        from: from,
        to: to,
        start: near(dates.first),
        code: code,
        seat: _after(t, 'seat', r'([A-Z0-9][A-Z0-9 ,-]{0,9})'),
      ),
    ];
  }
  if (most > 0 && car == most && car > hotel) {
    final a = dateAfter(r'pick[- ]?up|abholung') ?? dates.first, b = dateAfter(r'drop[- ]?off|return|r[üu]ckgabe');
    return [
      ReadBooking(
        kind: 'car',
        title: 'Car',
        from: _after(t, r'pick[- ]?up (?:location|at|from)|abholort'),
        start: near(a),
        end: near(b),
        code: code,
      ),
    ];
  }
  if (hotel >= 2 && hotel >= event) {
    final a = dateAfter(r'check[- ]?in|anreise|arriv[ée]e|llegada|entrada|arrival') ?? dates.first;
    final b =
        dateAfter(r'check[- ]?out|abreise|d[ée]part|salida|uscita|departure') ??
        dates.where((d) => d.value > a.value).firstOrNull;
    return [
      ReadBooking(
        kind: 'hotel',
        title: _hotelName(t),
        address: _after(t, r'address|adresse|direcci[oó]n|indirizzo|location'),
        start: near(a),
        end: near(b),
        code: code,
      ),
    ];
  }
  // What is left: something that happens at a time.
  final d = dateAfter(r'date|when|datum|fecha|quand') ?? dates.first;
  final title = t
      .split('\n')
      .map((l) => l.trim())
      .firstWhere(
        (l) =>
            l.length > 3 &&
            RegExp(r'[A-Za-zÀ-ž\u0900-\u0dff]{3}').hasMatch(l) &&
            !RegExp(r'^(your|ticket|order|booking|e-?ticket|dear)\b', caseSensitive: false).hasMatch(l),
        orElse: () => '',
      );
  return [
    ReadBooking(
      kind: 'event',
      title: title.length > 70 ? title.substring(0, 70) : title,
      address: _after(t, r'venue|location|address|adresse|ort|lieu|lugar'),
      start: near(d),
      code: code,
      seat: _after(t, r'seat|row', r'([A-Z0-9][A-Z0-9 ,-]{0,12})'),
    ),
  ];
}

String _hotelName(String t) {
  final said = _after(t, r'hotel name|property(?: name)?|accommodation|unterkunft|h[ée]bergement|alojamiento');
  if (said.length > 2) return said;
  for (final p in [
    r'(?:stay(?:ing)?|booking|reservation|room|confirmed) (?:is confirmed )?(?:at|in) (?:the )?([A-ZÀ-Ž][^\n,.!]{2,50})',
    r'^([^\n]{0,40}\b(?:Hotel|Hostel|Resort|Inn|Guest ?House|Palace|Suites|Residency|Homestay|Lodge|Pension|Hôtel)\b[^\n,.]{0,40})$',
    r'\b((?:The )?(?:[A-ZÀ-Ž][\w’\x27&-]+ ){0,4}(?:Hotel|Hostel|Resort|Palace|Residency|Hôtel)(?: [A-ZÀ-Ž][\w’\x27&-]+){0,4})',
  ]) {
    final m = RegExp(p, multiLine: true, unicode: true).firstMatch(t);
    if (m != null) return m[1]!.trim();
  }
  return '';
}

/// "From Delhi to Agra" in the ways that tickets write it.
(String, String) _ends(String t) {
  String clean(String s) =>
      s.replaceAll(RegExp(r'\s*[\(\[].*$'), '').replaceAll(RegExp(r'^[\s:>–-]+|[\s,.:–-]+$'), '').trim();
  const word = r"([A-ZÀ-Ž][\p{L}.’' ]{1,38}?)";
  for (final p in [
    '(?:^|\\b)from\\s*:?\\s*$word\\s*(?:\\([A-Z]{2,5}\\))?\\s*(?:\\n|\\bto\\b|→|➔|–)\\s*(?:to\\s*:?\\s*)?$word\\s*(?:\\(|\\n|,|\$|\\bon\\b|\\d)',
    '(?:^|\\n)\\s*(?:von|de|da)\\s*:?\\s*$word\\s*\\n\\s*(?:nach|bis|à|a)\\s*:?\\s*$word\\s*(?:\\n|\$)',
    '(?:^|\\n)$word\\s*(?:→|➔|⇒|->| – | - | to )\\s*$word\\s*(?:\\(|\\n|,|\$|\\d)',
  ]) {
    final m = RegExp(p, unicode: true).firstMatch(t) ?? RegExp(p, unicode: true, caseSensitive: false).firstMatch(t);
    if (m != null) return (clean(m[1]!), clean(m[2]!));
  }
  final a = clean(_after(t, r'\bfrom|departure station|boarding (?:at|station|point)|origin|abfahrt'));
  final b = clean(_after(t, r'\bto|arrival station|destination|ankunft'));
  return (a, b);
}

/// Numbers of flights that stand near two airports. Each one with the date and the times that follow it.
List<ReadBooking> _flights(String t, List<_Found> dates, List<_Found> times) {
  // Three large letters that are no airports.
  const no = {
    'PNR',
    'GST',
    'INR',
    'USD',
    'EUR',
    'GBP',
    'THE',
    'AND',
    'FOR',
    'NOT',
    'SMS',
    'PDF',
    'MON',
    'TUE',
    'WED',
    'THU',
    'FRI',
    'SAT',
    'SUN', //
    'JAN',
    'FEB',
    'MAR',
    'APR',
    'MAY',
    'JUN',
    'JUL',
    'AUG',
    'SEP',
    'OCT',
    'NOV',
    'DEC',
    'MRS',
    'MSR',
    'DOB',
    'SSR',
    'TAX',
    'FEE',
    'IST', //
    'UTC',
    'GMT',
    'ETA',
    'ETD',
    'VIA',
    'SEQ',
    'NIL',
    'YES',
    'KGS',
    'LTD',
    'PVT',
    'WEB',
    'APP',
    'CIN',
    'PAN',
    'HSN',
    'SAC',
    'YOU',
    'ALL',
  };
  final ports = [
    for (final m in RegExp(r'(?<![A-Z0-9])([A-Z]{3})(?![A-Z0-9])').allMatches(t))
      if (!no.contains(m[1])) (m.start, m[1]!),
  ];
  final numbers = <(int, String)>[], seen = <String>{};
  for (final m in RegExp(
    r'(?<![A-Z0-9])([A-Z][A-Z0-9]|[0-9][A-Z])[ -]?(\d{2,4})(?![\d:.,/]|\s?(?:kg|KG|am|pm|AM|PM|[-/]\d))',
  ).allMatches(t)) {
    final code = m[1]!;
    // Not "T3 21" or "A4 20": a gate, a paper.
    if (RegExp(r'^[A-Z]\d$').hasMatch(code) &&
        !const {'G8', 'I5', 'U2', 'W6', 'S7', 'B6', 'G9', 'Z2', 'D7', 'H1', 'J2', 'F9'}.contains(code))
      continue;
    if (const {'NO', 'RS', 'ID', 'PO', 'ST', 'RD', 'KG', 'AM', 'PM', 'GB', 'PC', 'NR'}.contains(code) &&
        m[0]!.contains(' '))
      continue;
    if (const {'RS', 'NO', 'PO', 'ST', 'RD', 'KG'}.contains(code)) continue;
    numbers.add((m.start, '$code ${m[2]}'));
  }
  final out = <ReadBooking>[], code = _code(t);
  for (final (i, (at, name)) in numbers.indexed) {
    if (!seen.add(name)) continue;
    final next = numbers.skip(i + 1).where((n) => n.$2 != name).firstOrNull?.$1 ?? t.length;
    final last = i == 0 ? 0 : numbers[i - 1].$1;
    // What belongs to a flight stands after its number, or just before it.
    List<T> around<T>(List<T> l, int Function(T) where, int most) {
      final after = l.where((x) => where(x) >= at && where(x) < next).take(most).toList();
      if (after.length >= most) return after;
      final before = l.where((x) => where(x) < at && where(x) > last && at - where(x) < 260).toList();
      return [...before.skip((before.length - (most - after.length)).clamp(0, before.length)), ...after];
    }

    final two = around(ports, (p) => p.$1, 2);
    if (two.length < 2 || two[0].$2 == two[1].$2) continue;
    final d = around(dates, (x) => x.at, 2), h = around(times, (x) => x.at, 2);
    if (d.isEmpty) continue;
    final first = d.first.value, goes = h.isEmpty ? -1 : h.first.value, lands = h.length < 2 ? null : h[1].value;
    out.add(
      ReadBooking(
        kind: 'flight',
        title: name,
        from: two[0].$2,
        to: two[1].$2,
        start: (first, goes),
        // Lands on the day that is written, else on the next one when the clock says so.
        end: lands == null
            ? null
            : (d.length > 1 && d[1].value - first == 1 ? d[1].value : (lands < goes ? first + 1 : first), lands),
        code: code,
        seat: _after(t.substring(at, next), 'seat', r'(\d{1,2}[A-K])\b'),
      ),
    );
  }
  return out;
}

/// Events of a calendar file.
List<ReadBooking> _calendar(String text) {
  // A long line goes on after a space at the start of the next one.
  final t = text.replaceAll(RegExp(r'\r?\n[ \t]'), '');
  final out = <ReadBooking>[];
  for (final e in t.split('BEGIN:VEVENT').skip(1)) {
    String of(String key) {
      final m = RegExp('^$key[^:\\n]*:(.*)\$', multiLine: true).firstMatch(e);
      return (m?[1] ?? '').trim().replaceAll(r'\,', ',').replaceAll(r'\n', '\n').replaceAll(r'\;', ';');
    }

    (int, int)? when(String key) {
      final m = RegExp(r'^(\d{4})(\d\d)(\d\d)(?:T(\d\d)(\d\d))?').firstMatch(of(key));
      if (m == null) return null;
      return (
        _day(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!)),
        m[4] == null ? -1 : int.parse(m[4]!) * 60 + int.parse(m[5]!),
      );
    }

    final title = of('SUMMARY'), low = title.toLowerCase(), start = when('DTSTART');
    if (start == null) continue;
    out.add(
      ReadBooking(
        kind: low.contains('flight') || RegExp(r'\b[A-Z0-9]{2} ?\d{2,4}\b.*\b[A-Z]{3}\b').hasMatch(title)
            ? 'flight'
            : low.contains('hotel') || low.contains('stay')
            ? 'hotel'
            : low.contains('train')
            ? 'train'
            : 'event',
        title: title,
        address: of('LOCATION'),
        start: start,
        end: when('DTEND'),
        code: _code(of('DESCRIPTION')),
      ),
    );
  }
  return out;
}
