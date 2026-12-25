import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The words on the screen. The English sentence is the key, so the code reads like the screen. `tool/words.dart` collects
/// all of them into `en.arb`, and `assets/words/<language>.json` has the others: `{"Where to?": "कहाँ जाना है?"}`.
String w(String english, [Map<String, Object> parts = const {}]) =>
    Words._now[english] == null ? Words._apart(Words._fill(english, parts)) : Words._fill(Words._now[english]!, parts);

/// One or many: `wn(3, '{n} place', '{n} places')`. A language with more forms keeps them as `one|few|many|other`.
String wn(num n, String one, String many, [Map<String, Object> parts = const {}]) {
  final all = {'n': n, ...parts};
  final other = Words._now[many];
  if (other == null) return Words._apart(Words._fill(n == 1 ? one : many, all));
  final forms = other.split('|');
  if (forms.length == 1) return Words._fill(n == 1 ? Words._now[one] ?? other : other, all);
  return Words._fill(forms[Words.form(Words.language, n).clamp(0, forms.length - 1)], all);
}

/// The first letter large, for a line that is put together from parts.
String large(String s) => s.isEmpty ? s : s.substring(0, 1).toUpperCase() + s.substring(1);

abstract final class Words {
  static const languages = {
    'en': 'English', 'hi': 'हिन्दी', 'pa': 'ਪੰਜਾਬੀ', 'bn': 'বাংলা', 'ta': 'தமிழ்', 'te': 'తెలుగు', 'mr': 'मराठी', //
    'gu': 'ગુજરાતી', 'ur': 'اردو', 'es': 'Español', 'fr': 'Français', 'de': 'Deutsch', 'pt': 'Português', //
    'it': 'Italiano', 'nl': 'Nederlands', 'pl': 'Polski', 'tr': 'Türkçe', 'ar': 'العربية', 'ru': 'Русский', //
    'uk': 'Українська', 'id': 'Bahasa Indonesia', 'vi': 'Tiếng Việt', 'th': 'ไทย', 'ja': '日本語', 'zh': '中文', //
  };

  static String language = 'en';
  static bool get rightToLeft => language == 'ar' || language == 'ur';
  static Map<String, String> _now = const {};

  /// Tells the app to build again.
  static final ValueNotifier<int> changed = ValueNotifier(0);

  static Future<void> use(String code) async {
    final to = languages.containsKey(code) ? code : 'en';
    var words = const <String, String>{};
    if (to != 'en') {
      try {
        words = (jsonDecode(await rootBundle.loadString('assets/words/$to.json')) as Map).cast<String, String>();
      } on Object {
        words = const {}; // English is always there
      }
    }
    _now = words;
    language = to;
    changed.value++;
  }

  @visibleForTesting
  static void set(String code, Map<String, String> words) {
    language = code;
    _now = words;
  }

  /// English between words that run from right to left keeps its full stop at its own end.
  static String _apart(String s) => rightToLeft && s.isNotEmpty ? '\u2066$s\u2069' : s;

  static String _fill(String s, Map<String, Object> parts) =>
      parts.isEmpty ? s : s.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) => '${parts[m[1]] ?? m[0]}');

  /// Which form a number takes: 0 one, 1 few, 2 many or other.
  static int form(String language, num n) {
    final i = n.toInt(), t = i % 10, h = i % 100;
    return switch (language) {
      'ru' || 'uk' => t == 1 && h != 11 ? 0 : (t >= 2 && t <= 4 && (h < 12 || h > 14) ? 1 : 2),
      'pl' => i == 1 ? 0 : (t >= 2 && t <= 4 && (h < 12 || h > 14) ? 1 : 2),
      'ar' => i == 1 ? 0 : (h >= 3 && h <= 10 ? 1 : 2),
      'fr' || 'pt' || 'hi' || 'bn' || 'gu' => i <= 1 ? 0 : 2,
      'ja' || 'zh' || 'th' || 'vi' || 'id' => 2,
      _ => n == 1 ? 0 : 2,
    };
  }
}
