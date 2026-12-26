import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;
import 'package:speech_to_text/speech_to_text.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/give_back.dart';
import '../core/leave.dart';
import '../core/log.dart';
import '../core/models.dart';
import '../core/net/client.dart';
import '../core/settings.dart';
import '../core/words/words.dart';

/// Whisper tiny: hears 99 languages on the device.
final listenModel = Model(
  id: 'whisper-tiny',
  from: Uri.parse(
    'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-tiny.tar.bz2',
  ),
  bytes: 116204861,
  wants: const ['tiny-encoder.int8.onnx', 'tiny-decoder.int8.onnx', 'tiny-tokens.txt'],
);

/// Listens and gives back what was said, or null. The voice never leaves the device.
Future<String?> listenForWords(BuildContext context) => showGeneralDialog<String>(
  context: context,
  barrierDismissible: false,
  transitionDuration: YfMotion.quick,
  pageBuilder: (_, _, _) => const _Listening(),
);

/// Somebody who turns a voice into words.
abstract class Ear {
  /// 0 to 1, for the picture of the voice.
  final ValueNotifier<double> level = ValueNotifier(0);

  /// The words so far.
  final ValueNotifier<String> words = ValueNotifier('');

  /// Completes with everything that was said.
  Future<String> listen();
  Future<void> enough();
  Future<void> cancel();
}

/// Our own, on every system.
class WhisperEar extends Ear {
  final AudioRecorder _mic = AudioRecorder();
  final BytesBuilder _heard = BytesBuilder(copy: false);
  StreamSubscription<Uint8List>? _sound;
  final Completer<void> _end = Completer();
  bool _cancelled = false;

  static const rate = 16000;

  @override
  Future<String> listen() async {
    if (!await _mic.hasPermission()) throw AppFailure('mic', w('yfgo may not use the microphone.'));
    final sound = await _mic.startStream(
      const RecordConfig(encoder: AudioEncoder.pcm16bits, sampleRate: rate, numChannels: 1, noiseSuppress: true),
    );
    var talked = 0.0, quiet = 0.0, all = 0.0, floor = 0.02;
    _sound = sound.listen(
      (b) {
        _heard.add(b);
        final s = Int16List.sublistView(Uint8List.fromList(b.length.isEven ? b : b.sublist(0, b.length - 1)));
        if (s.isEmpty) return;
        final loud = loudness(s), time = s.length / rate;
        all += time;
        // What is always there is not the voice.
        floor = math.min(floor * 1.002 + 0.00001, math.max(loud, 0.002));
        level.value = (loud * 6).clamp(0, 1).toDouble();
        if (loud > math.max(0.012, floor * 3)) {
          talked += time;
          quiet = 0;
        } else {
          quiet += time;
        }
        if ((talked > 0.3 && quiet > 1.3) || all > 14 || (talked < 0.3 && all > 7)) enough();
      },
      onDone: enough,
      onError: (Object e) => enough(),
    );
    await _end.future;
    await _close();
    if (_cancelled || talked < 0.15) return '';
    return hear(_heard.takeBytes(), Words.language);
  }

  static double loudness(Int16List s) {
    var sum = 0.0;
    for (final v in s) {
      sum += v * v / (32768 * 32768);
    }
    return math.sqrt(sum / s.length);
  }

  /// The words in a sound: 16 bit, one channel, 16,000 a second.
  static Future<String> hear(Uint8List pcm, String language) async {
    final m = listenModel;
    final files = (m.file('tiny-encoder.int8.onnx'), m.file('tiny-decoder.int8.onnx'), m.file('tiny-tokens.txt'));
    final said = await Isolate.run(() => _hear(pcm, language, files));
    // Whisper writes sentences, and what it hears in silence in brackets.
    return said.replaceAll(RegExp(r'\[[^\]]*\]|\([^)]*\)'), '').trim().replaceFirst(RegExp(r'[.!?।。]+$'), '').trim();
  }

  static String _hear(Uint8List pcm, String language, (String, String, String) f) {
    sherpa.initBindings();
    final r = sherpa.OfflineRecognizer(
      sherpa.OfflineRecognizerConfig(
        model: sherpa.OfflineModelConfig(
          whisper: sherpa.OfflineWhisperModelConfig(
            encoder: f.$1,
            decoder: f.$2,
            language: language,
            tailPaddings: 800,
          ),
          tokens: f.$3,
          modelType: 'whisper',
          numThreads: 2,
          debug: false,
        ),
      ),
    );
    final s = r.createStream(), i = Int16List.sublistView(pcm, 0, pcm.length ~/ 2 * 2);
    final samples = Float32List(i.length);
    for (var k = 0; k < i.length; k++) {
      samples[k] = i[k] / 32768;
    }
    s.acceptWaveform(samples: samples, sampleRate: rate);
    r.decode(s);
    final text = r.getResult(s).text;
    s.free();
    r.free();
    return text;
  }

  @override
  Future<void> enough() async => _end.isCompleted ? null : _end.complete();
  @override
  Future<void> cancel() async {
    _cancelled = true;
    if (!_end.isCompleted) _end.complete();
    await _close();
  }

  Future<void> _close() async {
    await _sound?.cancel();
    _sound = null;
    try {
      await _mic.dispose();
    } on Object catch (e) {
      Log.warn('mic', e);
    }
    unawaited(giveSoundBack(() => false));
  }
}

/// The one of the system, and only when it listens on the device itself.
class SystemEar extends Ear {
  SystemEar._(this._speech);
  final SpeechToText _speech;
  final Completer<String> _end = Completer();

  static Future<SystemEar?> open() async {
    if (!Platform.isAndroid && !Platform.isIOS && !Platform.isMacOS) return null;
    try {
      final s = SpeechToText();
      SystemEar? me;
      final fine = await s.initialize(onError: (e) => me?._failed(e.errorMsg), onStatus: (x) => me?._status(x));
      return fine ? me = SystemEar._(s) : null;
    } on Object catch (e) {
      Log.warn('mic', e);
      return null;
    }
  }

  void _failed(String why) {
    Log.say('mic', why);
    if (!_end.isCompleted) _end.completeError(AppFailure('mic-system', w('This device cannot listen by itself.')));
  }

  void _status(String s) {
    if (s == 'done' && !_end.isCompleted) _end.complete(words.value);
  }

  @override
  Future<String> listen() async {
    await _speech.listen(
      onResult: (r) {
        words.value = r.recognizedWords;
        if (r.finalResult && !_end.isCompleted) _end.complete(r.recognizedWords);
      },
      onSoundLevelChange: (l) => level.value = ((l + 2) / 12).clamp(0, 1).toDouble(),
      listenOptions: SpeechListenOptions(
        onDevice: true,
        partialResults: true,
        listenFor: const Duration(seconds: 14),
        pauseFor: const Duration(seconds: 2),
        listenMode: ListenMode.search,
      ),
    );
    return _end.future;
  }

  @override
  Future<void> enough() => _speech.stop();
  @override
  Future<void> cancel() async {
    if (!_end.isCompleted) _end.complete('');
    await _speech.cancel();
  }
}

enum _At { start, listening, thinking, model, loading, failed }

class _Listening extends ConsumerStatefulWidget {
  const _Listening();
  @override
  ConsumerState<_Listening> createState() => _ListeningState();
}

class _ListeningState extends ConsumerState<_Listening> {
  _At _at = _At.start;
  Ear? _ear;
  AppFailure? _why;
  double _done = 0;
  StreamSubscription<double>? _load;
  bool _systemFails = false;

  @override
  void initState() {
    super.initState();
    _begin();
  }

  @override
  void dispose() {
    _load?.cancel().ignore();
    _ear?.cancel();
    super.dispose();
  }

  Future<void> _begin() async {
    Ear? ear = listenModel.here ? WhisperEar() : null;
    if (ear == null && !_systemFails) ear = await SystemEar.open();
    if (!mounted) return;
    if (ear == null) return setState(() => _at = _At.model);
    _ear = ear;
    setState(() => _at = _At.listening);
    try {
      final said = await ear.listen();
      if (!mounted) return;
      if (said.trim().isEmpty) {
        return setState(() {
          _at = _At.failed;
          _why = AppFailure('silent', w('Nothing was heard.'));
        });
      }
      leave(context, said.trim());
    } on Object catch (e) {
      Log.warn('mic', e);
      if (!mounted) return;
      final f = AppFailure.of(e);
      if (f.code == 'mic-system') {
        _systemFails = true;
        return setState(() => _at = _At.model);
      }
      setState(() {
        _at = _At.failed;
        _why = f.code == 'other' ? AppFailure('mic', w('The microphone does not answer.')) : f;
      });
    }
  }

  void _enough() {
    setState(() => _at = _At.thinking);
    _ear?.enough();
  }

  void _get() {
    setState(() => _at = _At.loading);
    _load = listenModel
        .load(ref.read(clientProvider))
        .listen(
          (d) => setState(() => _done = d),
          onError: (Object e) => setState(() {
            _at = _At.failed;
            _why = AppFailure.of(e);
          }),
          onDone: () => listenModel.here && mounted ? _begin() : null,
        );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, on = p.onAccent, a = ref.watch(amountsProvider);
    Text big(String s) => Text(
      s,
      textAlign: TextAlign.center,
      style: YfType.headline.copyWith(color: on),
    );
    Text small(String s) => Text(
      s,
      textAlign: TextAlign.center,
      style: YfType.body.copyWith(color: on),
    );
    Widget button(String s, VoidCallback f, {bool strong = false}) => YfPress(
      onTap: f,
      color: strong ? on : on.withValues(alpha: 0.16),
      child: SizedBox(
        height: YfSize.primary,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 26),
          child: Center(
            widthFactor: 1,
            child: Text(s, style: YfType.strong.copyWith(color: strong ? p.accent : on)),
          ),
        ),
      ),
    );
    return Material(
      color: p.accent,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 22,
                children: [
                  if (_ear != null && (_at == _At.listening || _at == _At.start))
                    _Voice(level: _ear!.level, colour: on)
                  else
                    Icon(PhFill.microphone, size: 54, color: on),
                  switch (_at) {
                    _At.start => big(w('One moment')),
                    _At.listening => ValueListenableBuilder(
                      valueListenable: _ear!.words,
                      builder: (_, s, _) => Semantics(liveRegion: true, child: big(s.isEmpty ? w('Where to?') : s)),
                    ),
                    _At.thinking => big(w('One moment')),
                    _At.model => big(w('Listening without internet')),
                    _At.loading => big(w('Loading, {n}%', {'n': (_done * 100).round()})),
                    _At.failed => big(_why?.say ?? ''),
                  },
                  if (_at == _At.model) ...[
                    small(
                      w(
                        'yfgo needs a model for that, {size}, once. Then your voice stays on this device, in every language of the app.',
                        {'size': a.bytes(listenModel.bytes)},
                      ),
                    ),
                    button(w('Load it'), _get, strong: true),
                  ],
                  if (_at == _At.loading)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: _done,
                        minHeight: 10,
                        color: on,
                        backgroundColor: on.withValues(alpha: 0.25),
                      ),
                    ),
                  if (_at == _At.listening) button(w('Done'), _enough, strong: true),
                  if (_at == _At.failed)
                    button(w('Try again'), () {
                      setState(() => _at = _At.start);
                      _ear = null;
                      _begin();
                    }, strong: true),
                  button(_at == _At.model ? w('Type instead') : w('Cancel'), () => leave(context)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Rings that grow with the voice.
class _Voice extends StatelessWidget {
  const _Voice({required this.level, required this.colour});
  final ValueNotifier<double> level;
  final Color colour;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: level,
    builder: (context, l, child) => SizedBox.square(
      dimension: 170,
      child: Center(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          width: 92 + l * 78,
          height: 92 + l * 78,
          decoration: BoxDecoration(shape: BoxShape.circle, color: colour.withValues(alpha: 0.18)),
          child: child,
        ),
      ),
    ),
    child: Icon(PhFill.microphone, size: 44, color: colour),
  );
}
