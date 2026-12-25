import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/words/words.dart';

/// Every language that can be chosen speaks on the main pages, with the same parts in every sentence, and no word is left over.
void main() {
  final code = [
    for (final f in Directory('lib').listSync(recursive: true))
      if (f is File && f.path.endsWith('.dart')) f.readAsStringSync(),
  ].join().replaceAll(RegExp(r"'\s+'"), '');
  Set<String> parts(String s) => {for (final m in RegExp(r'\{\w+\}').allMatches(s)) m[0]!};

  test('every language has the main words', () {
    Set<String>? keys;
    for (final l in Words.languages.keys.where((l) => l != 'en')) {
      final all = (jsonDecode(File('assets/words/$l.json').readAsStringSync()) as Map).cast<String, String>();
      keys ??= all.keys.toSet();
      expect(all.keys.toSet(), keys, reason: l);
      for (final MapEntry(:key, :value) in all.entries) {
        expect(value.trim(), isNotEmpty, reason: '$l $key');
        expect(parts(value), parts(key), reason: '$l $key');
      }
    }
    for (final k in keys!) {
      expect(code, contains("'$k'"), reason: 'nobody says "$k"');
    }
  });
}
