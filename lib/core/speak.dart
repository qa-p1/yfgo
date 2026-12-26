import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'log.dart';
import 'voices.dart';
import 'words/words.dart';

/// Reads something aloud with the voice of the system, made on the device. Guidance has its own voice.
abstract final class Speak {
  static Future<FlutterTts>? _tts;
  static Process? _process;

  /// The voice of the system. There is one for the whole app, because the plugin has one line for its answers: a second voice would
  /// take them from the first, and that would never hear that its sentence is over.
  static Future<FlutterTts> voice() => _tts ??= _make().onError((Object e, StackTrace s) {
    _tts = null; // the next one tries again
    Error.throwWithStackTrace(e, s);
  });

  static Future<FlutterTts> _make() async {
    final t = FlutterTts()
      ..setCompletionHandler(() => now.value = null)
      ..setCancelHandler(() => now.value = null)
      ..setErrorHandler((e) {
        Log.say('voice', 'failed');
        now.value = null;
      });
    // Heard also when the switch at the side of an iPhone is on silent, and beside the music of other apps, which gets quieter.
    if (Platform.isIOS) {
      await t.setSharedInstance(true);
      await t.setIosAudioCategory(IosTextToSpeechAudioCategory.playback, [
        IosTextToSpeechAudioCategoryOptions.duckOthers,
        IosTextToSpeechAudioCategoryOptions.mixWithOthers,
        IosTextToSpeechAudioCategoryOptions.interruptSpokenAudioAndMixWithOthers,
      ], IosTextToSpeechAudioMode.voicePrompt);
      await t.autoStopSharedSession(true);
    }
    if (Platform.isAndroid) await t.setAudioAttributesForNavigation();
    return t;
  }

  /// What is read now, null when it is quiet.
  static final ValueNotifier<String?> now = ValueNotifier(null);

  /// The voice that the person chose for guidance, for what yfgo tells by itself: stories, names, a stop. Set by guidance.
  static Future<void> Function(String text)? chosen;

  /// Seconds until guidance has to say something. Whoever wants to tell a story looks first whether there is room.
  static double Function() room = () => double.infinity;

  /// A short tick from a side: -1 is left, 1 is right.
  static Future<void> Function(double side)? tick;

  /// Something loud and short: the wake before a stop.
  static Future<void> Function()? ring;

  /// Says something with the chosen voice, else with the one of the system.
  static Future<void> tell(String text) => (chosen ?? say)(text);

  /// Whether this device has a voice: on Linux only when a speech program is there.
  static Future<bool> can() async {
    if (!Platform.isLinux) return true;
    return (await _linux()) != null;
  }

  static Future<String?> _linux() async {
    for (final p in const ['spd-say', 'espeak-ng', 'espeak']) {
      try {
        if ((await Process.run('which', [p])).exitCode == 0) return p;
      } on Object {
        return null;
      }
    }
    return null;
  }

  static final Map<String, Map<String, String>?> _best = {};

  /// Gives a language to the voice of the system, and the best voice that the device has for it.
  static Future<void> take(FlutterTts t, String language) async {
    if (!_best.containsKey(language)) {
      try {
        _best[language] = bestVoice(
          await t.getVoices,
          language,
          country: Platform.localeName.split(RegExp('[_.-]')).elementAtOrNull(1) ?? '',
        );
      } on Object catch (e) {
        Log.warn('voice', e);
        _best[language] = null;
      }
    }
    await t.setLanguage(language);
    if (_best[language] case final v?) await t.setVoice(v);
  }

  static Future<void> say(String text, {String? language}) async {
    await stop();
    now.value = text;
    final l = language ?? Words.language;
    try {
      if (Platform.isLinux) {
        final p = await _linux();
        if (p == null) {
          now.value = null;
          return;
        }
        final run = _process = await Process.start(p, [
          if (p == 'spd-say') ...['-w', '-l', l] else ...['-v', l],
          text,
        ]);
        unawaited(run.exitCode.then((_) => now.value == text ? now.value = null : null));
        return;
      }
      final t = await voice();
      await take(t, l);
      if (now.value != text) return; // stopped, or another one meanwhile
      await t.speak(spoken(text, l), focus: true);
    } on Object catch (e) {
      Log.warn('voice', e);
      now.value = null;
    }
  }

  static Future<void> stop() async {
    now.value = null;
    _process?.kill();
    _process = null;
    if (_tts case final t?) await (await t).stop();
  }
}
