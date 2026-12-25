/// The best voice of the system for a language, of what the system lists. Null: the one it takes by itself.
///
/// An iPhone lists more than a hundred, most of them small and flat, some of them jokes. The better ones that somebody loaded in
/// the settings are marked, but never taken by themselves.
Map<String, String>? bestVoice(Object? all, String language, {String country = ''}) {
  if (all is! List) return null;
  Map<String, String>? best;
  var most = 0;
  for (final v in all.whereType<Map<Object?, Object?>>()) {
    final m = v.map((k, x) => MapEntry('$k', '$x'));
    final locale = (m['locale'] ?? '').replaceAll('_', '-').toLowerCase(), parts = locale.split('-');
    if (parts.first != language.toLowerCase()) continue;
    final id = (m['identifier'] ?? '').toLowerCase(), name = m['name'] ?? '';
    // Old robots and voices for fun.
    if (id.contains('eloquence') || id.contains('.speech.synthesis.voice.') || _jokes.contains(name)) continue;
    if (m['network_required'] == '1' || (m['features'] ?? '').contains('notInstalled')) continue;
    var n = switch (m['quality']) {
      'premium' || 'very high' => 400,
      'enhanced' || 'high' => 300,
      'normal' || 'default' => 100,
      'low' || 'very low' => 10,
      _ => 50,
    };
    if (country.isNotEmpty && parts.contains(country.toLowerCase())) n += 20;
    if (language == 'en' && parts.contains('us')) n += 5;
    if (n > most) (best, most) = (m, n);
  }
  // Among equals the system knows best which one it prefers.
  return best == null || most < 200
      ? null
      : {
          for (final k in const ['name', 'locale', 'identifier']) k: ?best[k],
        };
}

const _jokes = {
  'Albert', 'Bad News', 'Bahh', 'Bells', 'Boing', 'Bubbles', 'Cellos', 'Good News', 'Jester', 'Organ', 'Superstar', //
  'Trinoids', 'Whisper', 'Wobble', 'Zarvox', 'Fred', 'Junior', 'Kathy', 'Ralph',
};

/// A text as it is best read aloud: "NH 48" letter by letter, short words in full, no marks that a voice stumbles over.
String spoken(String text, String language) {
  var t = text.replaceAllMapped(
    RegExp(r'\b([A-Z]{1,4})[ -]?(\d{1,4})([A-Z]?)\b'),
    (m) => '${m[1]!.split('').join(' ')} ${m[2]}${m[3]!.isEmpty ? '' : ' ${m[3]}'}',
  );
  t = t.replaceAll(RegExp(r'\s*[;|/]\s*'), ', ').replaceAll(RegExp(r'[()"“”*_#]'), ' ');
  if (language == 'en') {
    t = t.replaceAllMapped(
      RegExp(r'\b(Rd|Ave|Av|Blvd|Hwy|Ln|Dr|Sq|Pkwy|Expy|Jn|Jct|Opp|Nr|Govt|Hosp)\b\.?(?=[ ,]|$)'),
      (m) => _full[m[1]] ?? m[0]!,
    );
  }
  return t.replaceAll(RegExp(' +'), ' ').replaceAll(' ,', ',').trim();
}

const _full = {
  'Rd': 'Road', 'Ave': 'Avenue', 'Av': 'Avenue', 'Blvd': 'Boulevard', 'Hwy': 'Highway', 'Ln': 'Lane', 'Dr': 'Drive', //
  'Sq': 'Square', 'Pkwy': 'Parkway', 'Expy': 'Expressway', 'Jn': 'Junction', 'Jct': 'Junction', 'Opp': 'opposite', //
  'Nr': 'near', 'Govt': 'Government', 'Hosp': 'Hospital',
};
