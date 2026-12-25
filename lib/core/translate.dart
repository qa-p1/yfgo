import 'dart:io';

import 'package:google_mlkit_language_id/google_mlkit_language_id.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';

import 'errors.dart';
import 'log.dart';
import 'words/words.dart';

/// Turns words into another language on the phone itself, with ML Kit. The words never leave the device. A language is loaded once, about 30 MB.
abstract final class Translate {
  static bool get can => Platform.isAndroid || Platform.isIOS;

  static TranslateLanguage? _of(String code) =>
      TranslateLanguage.values.where((l) => l.bcpCode == code.split('-').first).firstOrNull;

  /// The language of [text], two letters, or empty when nobody can tell.
  static Future<String> languageOf(String text) async {
    final id = LanguageIdentifier(confidenceThreshold: 0.35);
    try {
      final l = await id.identifyLanguage(text);
      return l == 'und' ? '' : l.split('-').first;
    } on Object catch (e) {
      Log.say('translate', '${e.runtimeType}');
      return '';
    } finally {
      await id.close();
    }
  }

  /// Which of the two languages are not on the phone yet.
  static Future<List<String>> missing(String from, String to) async {
    final m = OnDeviceTranslatorModelManager();
    return [
      for (final l in {from, to, 'en'})
        if (!await m.isModelDownloaded(l)) l,
    ];
  }

  static Future<void> load(List<String> languages) async {
    final m = OnDeviceTranslatorModelManager();
    for (final l in languages) {
      if (!await m.downloadModel(l, isWifiRequired: false)) {
        throw AppFailure('translate', w('The language could not be loaded. Try again with internet.'));
      }
    }
  }

  static Future<String> say(String text, String from, String to) async {
    final a = _of(from), b = _of(to);
    if (a == null || b == null) throw AppFailure('translate', w('This language cannot be translated on the phone.'));
    final t = OnDeviceTranslator(sourceLanguage: a, targetLanguage: b);
    try {
      return [for (final line in text.split('\n')) line.trim().isEmpty ? '' : await t.translateText(line)].join('\n');
    } finally {
      await t.close();
    }
  }
}
