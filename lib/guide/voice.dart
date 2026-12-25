import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audio_session/audio_session.dart' as session;
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../core/bridge/api/guide.dart';
import '../core/folder.dart';
import '../core/log.dart';
import '../core/settings.dart';
import '../core/speak.dart';
import '../core/voices.dart';
import '../core/words/words.dart';
import 'sounds.dart';
import 'voices.dart';

/// Who speaks: `natural`, `system`, `sounds` or `silent`. Where the natural voice is not loaded yet, the one of the system does.
const speakerSetting = Setting('guide.voice', 'natural');

const _before = Setting('guide.voice.before', 'natural');

/// Silent, or again the one who spoke before.
void hush(Settings s, {required bool on}) {
  final now = s.get(speakerSetting);
  if (on && now != 'silent') {
    s
      ..put(_before, now)
      ..put(speakerSetting, 'silent');
  } else if (!on && now == 'silent') {
    s.put(speakerSetting, s.get(_before));
  }
}

/// How much: `all`, `less`, `alerts` or `nothing`, by the names of [YfLevel].
const levelSetting = Setting('guide.level', 'all');

/// Only warnings while music plays.
const musicSetting = Setting('guide.music', false);

/// Empty: the language of the app.
const voiceLanguage = Setting('guide.language', '');

/// Which of the ten natural voices.
const naturalSetting = Setting('guide.natural', 1);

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

  /// Whether the natural voice is on the device and speaks the language of the voice.
  bool get natural => naturalLanguages.contains(talkLanguage(ref.read(settingsProvider))) && naturalModel.here;

  /// Gets everything ready, so that the first turn is not late.
  Future<void> warm() async {
    if (kept != null) return;
    if (_get(speakerSetting) == 'natural' && natural) {
      unawaited((_natural ??= NaturalSpeaker()).ready.catchError((Object e) => Log.warn('voice', e)));
    }
  }

  /// What will probably be said next. The natural voice makes it now, so that it is there in the moment it is needed.
  void prepare(List<String> texts) {
    if (kept != null || _get(speakerSetting) != 'natural' || !natural) return;
    final l = talkLanguage(ref.read(settingsProvider));
    (_natural ??= NaturalSpeaker()).prepare([for (final t in texts) spoken(t, l)], l, _get(naturalSetting));
  }

  /// The model was removed or loaded: the next sentence looks again.
  void forget() {
    _natural?.close();
    _natural = null;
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
    if (_get(speakerSetting) == 'natural' && natural) {
      try {
        final w = await (_natural ??= NaturalSpeaker()).say(
          spoken(text, talkLanguage(ref.read(settingsProvider))),
          talkLanguage(ref.read(settingsProvider)),
          _get(naturalSetting),
        );
        if (run != _run || await _play(w, 'said')) return;
      } on Object catch (e) {
        Log.warn('voice', e);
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
      await Speak.take(t, l);
      await t.speak(spoken(text, l), focus: true);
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

  /// A short tick from the left (-1) or the right (1), before the name of what is there.
  Future<void> tick(double side) => kept != null
      ? Future.sync(() => kept!.add('tick ${side.toStringAsFixed(1)}'))
      : _play(tones(const [(880, 90)]), 'tick', side: side.clamp(-1, 1).toDouble());

  /// Whether it plays.
  Future<bool> _play(Uint8List wav, String name, {double side = 0}) async {
    try {
      final p = _player ??= AudioPlayer();
      if (Platform.isAndroid || Platform.isIOS) await p.setAudioContext(_beside);
      final f = File('${Folder.folder('voice').path}/$name.wav');
      await p.stop();
      await f.writeAsBytes(wav, flush: true);
      await p.play(DeviceFileSource(f.path), balance: side);
      return true;
    } on Object catch (e) {
      Log.warn('voice', e);
      return false;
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

/// The natural voice in an isolate of its own, so that no frame waits for it.
class NaturalSpeaker {
  NaturalSpeaker() {
    _start();
  }
  final Completer<SendPort> _to = Completer();
  Isolate? _isolate;
  final _from = ReceivePort();
  final Map<int, Completer<Uint8List>> _open = {};
  int _id = 0;

  /// Sentences that were made before: "Now turn left" comes again and again.
  final Map<(String, String, int), Uint8List> _made = {};

  Future<void> get ready => _to.future.then((_) {});

  List<(String, String, int)> _later = const [];

  /// Makes sentences ahead, one after the other, and never while somebody waits for another one.
  void prepare(List<String> texts, String language, int voice) {
    _later = [for (final t in texts) (t, language, voice)];
    _ahead();
  }

  Future<void> _ahead() async {
    while (_open.isEmpty && _later.isNotEmpty) {
      final (t, l, v) = _later.first;
      _later = _later.sublist(1);
      if (_made.containsKey((t, l, v))) continue;
      try {
        await say(t, l, v);
      } on Object catch (e) {
        Log.warn('voice', e);
        return;
      }
    }
  }

  Future<void> _start() async {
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
      final f = File(naturalModel.file('tts.json')).parent.path;
      _isolate = await Isolate.spawn(_work, (_from.sendPort, f));
    } on Object catch (e) {
      if (!_to.isCompleted) _to.completeError(e);
    }
  }

  /// The sentence as a sound file. Late is worth nothing on the road: after five seconds it is a failure.
  Future<Uint8List> say(String text, String language, int voice) async {
    final key = (text, language, voice);
    if (_made.remove(key) case final w?) return _made[key] = w; // the ones that come again stay longest
    final id = _id++, c = _open[id] = Completer<Uint8List>();
    final p = await _to.future.timeout(const Duration(seconds: 8));
    p.send((id, text, language, voice));
    final Uint8List w;
    try {
      w = await c.future.timeout(const Duration(seconds: 5));
    } finally {
      _open.remove(id);
    }
    if (_made.length > 40) _made.remove(_made.keys.first);
    _made[key] = w;
    unawaited(_ahead());
    return w;
  }

  void close() {
    _isolate?.kill();
    _from.close();
  }

  static void _work((SendPort, String) x) {
    final (back, f) = x;
    final sherpa.OfflineTts tts;
    try {
      sherpa.initBindings();
      tts = sherpa.OfflineTts(
        sherpa.OfflineTtsConfig(
          model: sherpa.OfflineTtsModelConfig(
            supertonic: sherpa.OfflineTtsSupertonicModelConfig(
              durationPredictor: '$f/duration_predictor.int8.onnx',
              textEncoder: '$f/text_encoder.int8.onnx',
              vectorEstimator: '$f/vector_estimator.int8.onnx',
              vocoder: '$f/vocoder.int8.onnx',
              ttsJson: '$f/tts.json',
              unicodeIndexer: '$f/unicode_indexer.bin',
              voiceStyle: '$f/voice.bin',
            ),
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
      final (id, text, language, voice) = m as (int, String, String, int);
      try {
        final a = tts.generateWithConfig(
          text: text,
          config: sherpa.OfflineTtsGenerationConfig(sid: voice, extra: {'lang': language}),
        );
        if (a.samples.length < a.sampleRate ~/ 5) throw StateError('no sound');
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
