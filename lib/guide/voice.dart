import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audio_session/audio_session.dart' as session;
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../core/bridge/api/guide.dart';
import '../core/folder.dart';
import '../core/log.dart';
import '../core/settings.dart';
import '../core/speak.dart';
import '../core/words/words.dart';
import 'sounds.dart';
import 'voices.dart';

/// Who speaks: `natural`, `system`, `sounds` or `silent`.
const speakerSetting = Setting('guide.voice', 'system');

/// How much: `all`, `less`, `alerts` or `nothing`, by the names of [YfLevel].
const levelSetting = Setting('guide.level', 'all');

/// Only warnings while music plays.
const musicSetting = Setting('guide.music', false);

/// Empty: the language of the app.
const voiceLanguage = Setting('guide.language', '');

/// The id of the natural voice. Empty: the first of the language that is on the device.
const naturalSetting = Setting('guide.natural', '');

/// The languages that have all sentences of guidance, in `assets/talk/`.
const talkLanguages = [
  'ar', 'bn', 'de', 'en', 'es', 'fr', 'gu', 'hi', 'id', 'it', 'ja', 'ko', 'mr', 'nl', 'pa', 'pl', 'pt', 'ru', 'ta', //
  'te', 'th', 'tr', 'uk', 'ur', 'vi', 'zh',
];

String talkLanguage(Map<String, Object?> settings) {
  final own = Settings.read(settings, voiceLanguage);
  final l = own.isEmpty ? Words.language : own;
  return talkLanguages.contains(l) ? l : 'en';
}

final voiceProvider = Provider<Voice>((ref) {
  final v = Voice(ref);
  ref.onDispose(v.close);
  return v;
});

/// Says what guidance has to say. Music gets quieter for it and comes back. The newest sentence wins: an old one is worth nothing.
class Voice {
  Voice(this.ref);
  final Ref ref;

  /// Tests look here instead of listening.
  static List<String>? kept;

  FlutterTts? _tts;
  AudioPlayer? _player;
  NaturalSpeaker? _natural;
  int _run = 0;

  T _get<T extends Object>(Setting<T> s) => ref.read(settingsProvider.notifier).get(s);

  /// The natural voice that is on the device for the language of the voice, null without one.
  NaturalVoice? get natural {
    final l = talkLanguage(ref.read(settingsProvider)), own = _get(naturalSetting);
    final here = naturalVoices.where((v) => v.language == l && v.model.here);
    return here.where((v) => v.id == own).firstOrNull ?? here.firstOrNull;
  }

  /// Gets everything ready, so that the first turn is not late.
  Future<void> warm() async {
    if (kept != null) return;
    if (_get(speakerSetting) == 'natural') {
      final v = natural;
      if (v != null) unawaited(_open(v).ready.catchError((Object e) => Log.warn('voice', e)));
    }
  }

  NaturalSpeaker _open(NaturalVoice v) {
    if (_natural?.voice.id == v.id) return _natural!;
    _natural?.close();
    return _natural = NaturalSpeaker(v);
  }

  Future<void> say(YfSay s) async {
    if (kept != null) return kept!.add(s.text);
    final speaker = _get(speakerSetting);
    if (speaker == 'silent') return;
    if (_get(musicSetting) && s.kind != YfSayKind.alert && s.kind != YfSayKind.offWay && await _music()) return;
    speaker == 'sounds' ? await _play(tones(soundOf(s)), 'sound') : await words(s.text);
  }

  /// A sentence with the voice that is chosen. Where it cannot, the one of the system does.
  Future<void> words(String text) async {
    if (kept != null) return kept!.add(text);
    final run = ++_run;
    if (_get(speakerSetting) == 'natural') {
      final v = natural;
      if (v != null) {
        try {
          final w = await _open(v).say(text);
          if (run == _run) await _play(w, 'said');
          return;
        } on Object catch (e) {
          Log.warn('voice', e);
        }
      }
    }
    if (run == _run) await _system(text);
  }

  Future<void> _system(String text) async {
    final l = talkLanguage(ref.read(settingsProvider));
    if (Platform.isLinux) return Speak.say(text, language: l);
    try {
      final t = _tts ??= await _newTts();
      await t.stop();
      await t.setLanguage(l);
      await t.speak(text, focus: true);
    } on Object catch (e) {
      Log.warn('voice', e);
    }
  }

  static Future<FlutterTts> _newTts() async {
    final t = FlutterTts();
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

  static final _beside = AudioContext(
    android: const AudioContextAndroid(
      contentType: AndroidContentType.speech,
      usageType: AndroidUsageType.assistanceNavigationGuidance,
      audioFocus: AndroidAudioFocus.gainTransientMayDuck,
    ),
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.playback,
      options: const {AVAudioSessionOptions.duckOthers, AVAudioSessionOptions.mixWithOthers},
    ),
  );

  Future<void> _play(Uint8List wav, String name) async {
    try {
      final p = _player ??= AudioPlayer();
      if (Platform.isAndroid || Platform.isIOS) await p.setAudioContext(_beside);
      final f = File('${Folder.folder('voice').path}/$name.wav');
      await p.stop();
      await f.writeAsBytes(wav, flush: true);
      await p.play(DeviceFileSource(f.path));
    } on Object catch (e) {
      Log.warn('voice', e);
    }
  }

  /// Something loud and short that is not a sentence: the wake before a stop.
  Future<void> ring() => kept != null
      ? Future.sync(() => kept!.add('ring'))
      : _play(tones(const [(784, 180), (0, 60), (784, 180), (0, 60), (1047, 420)]), 'ring');

  static Future<bool> _music() async {
    try {
      if (Platform.isAndroid) return await session.AndroidAudioManager().isMusicActive();
      if (Platform.isIOS) return await session.AVAudioSession().isOtherAudioPlaying;
    } on Object catch (e) {
      Log.warn('voice', e);
    }
    return false;
  }

  Future<void> stop() async {
    _run++;
    await _tts?.stop();
    await _player?.stop();
    if (Platform.isLinux) await Speak.stop();
  }

  void close() {
    _natural?.close();
    _player?.dispose();
    _tts?.stop();
  }
}

/// A natural voice in an isolate of its own, so that no frame waits for it.
class NaturalSpeaker {
  NaturalSpeaker(this.voice) {
    _start();
  }
  final NaturalVoice voice;
  final Completer<SendPort> _to = Completer();
  Isolate? _isolate;
  final _from = ReceivePort();
  final Map<int, Completer<Uint8List>> _open = {};
  int _id = 0;

  Future<void> get ready => _to.future.then((_) {});

  Future<void> _start() async {
    final m = voice.model;
    _from.listen((x) {
      switch (x) {
        case final SendPort p:
          _to.complete(p);
        case (final int id, final TransferableTypedData d):
          _open.remove(id)?.complete(d.materialize().asUint8List());
        case (final int id, final String e):
          id < 0 && !_to.isCompleted
              ? _to.completeError(StateError(e))
              : _open.remove(id)?.completeError(StateError(e));
      }
    });
    try {
      final data = m.file('phontab');
      _isolate = await Isolate.spawn(_work, (
        _from.sendPort,
        m.file('.onnx'),
        m.file('tokens.txt'),
        File(data).parent.path,
      ));
    } on Object catch (e) {
      if (!_to.isCompleted) _to.completeError(e);
    }
  }

  /// The sentence as a sound file.
  Future<Uint8List> say(String text) async {
    final p = await _to.future, id = _id++;
    final c = _open[id] = Completer<Uint8List>();
    p.send((id, text));
    return c.future.timeout(const Duration(seconds: 8));
  }

  void close() {
    _isolate?.kill();
    _from.close();
  }

  static void _work((SendPort, String, String, String) x) {
    final (back, model, tokens, data) = x;
    final sherpa.OfflineTts tts;
    try {
      sherpa.initBindings();
      tts = sherpa.OfflineTts(
        sherpa.OfflineTtsConfig(
          model: sherpa.OfflineTtsModelConfig(
            vits: sherpa.OfflineTtsVitsModelConfig(model: model, tokens: tokens, dataDir: data),
            numThreads: 2,
            debug: false,
          ),
        ),
      );
    } on Object catch (e) {
      back.send((-1, '$e'));
      return;
    }
    final port = ReceivePort();
    back.send(port.sendPort);
    port.listen((m) {
      final (id, text) = m as (int, String);
      try {
        final a = tts.generate(text: text);
        final s = Int16List(a.samples.length);
        for (var i = 0; i < s.length; i++) {
          s[i] = (a.samples[i] * 32000).round().clamp(-32768, 32767);
        }
        back.send((id, TransferableTypedData.fromList([wav(s, a.sampleRate)])));
      } on Object catch (e) {
        back.send((id, '$e'));
      }
    });
  }
}

/// For tests of the page of voices.
@visibleForTesting
bool isRiff(Uint8List b) => b.length > 44 && b[0] == 0x52 && b[1] == 0x49;
