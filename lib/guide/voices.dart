import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/log.dart';
import '../core/models.dart';
import '../core/net/client.dart';
import '../core/net/line.dart';
import '../core/settings.dart';
import '../world/online.dart';
import 'voice.dart';

/// The natural voice that runs on the device: Supertonic 3, packed by the makers of sherpa-onnx. One model speaks all of
/// [naturalLanguages] with ten voices, the first five higher, the others lower. See docs/sources.md.
final naturalModel = Model(
  id: 'voice-supertonic-3',
  from: Uri.parse(
    'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/sherpa-onnx-supertonic-3-tts-int8-2026-05-11.tar.bz2',
  ),
  bytes: 128774318,
  wants: const ['.onnx', '.bin', 'tts.json', 'LICENSE'],
);

const naturalCount = 10;

/// The languages of guidance that the model speaks. For the others the voice of the system does.
const naturalLanguages = {
  'ar', 'de', 'en', 'es', 'fr', 'hi', 'id', 'it', 'ja', 'ko', 'nl', 'pl', 'pt', 'ru', 'tr', 'uk', 'vi', //
};

/// How far the loading of the natural voice is: null when it does not load.
class NaturalLoad {
  const NaturalLoad({this.far, this.failure, this.here = false});
  final double? far;
  final AppFailure? failure;
  final bool here;
}

final naturalLoadProvider = NotifierProvider<NaturalLoader, NaturalLoad>(NaturalLoader.new);

/// Loads the natural voice: when somebody asks for it, and by itself once the app has rested for a minute on a connection that costs
/// nothing. Without that nobody would ever hear it, because the voice of the system is there first.
class NaturalLoader extends Notifier<NaturalLoad> {
  StreamSubscription<double>? _load;
  Timer? _wait;
  bool _asked = false;

  /// The person stopped it or took it away: not again by itself.
  static const _no = Setting('guide.natural.no', false);

  @override
  NaturalLoad build() {
    ref
      ..onDispose(() {
        _load?.cancel().ignore();
        _wait?.cancel();
      })
      ..listen(mayLoadProvider, (_, on) {
        if (on) {
          _soon();
        } else if (!_asked) {
          _pause();
        }
      })
      ..listen(settingsProvider.select((s) => (Settings.read(s, speakerSetting), talkLanguage(s))), (_, _) => _soon());
    _soon();
    return NaturalLoad(here: naturalModel.here);
  }

  bool get _wanted {
    final s = ref.read(settingsProvider);
    return Settings.read(s, speakerSetting) == 'natural' &&
        !Settings.read(s, _no) &&
        naturalLanguages.contains(talkLanguage(s)) &&
        ref.read(mayLoadProvider) &&
        !naturalModel.here;
  }

  void _soon() {
    _wait?.cancel();
    if (Voice.kept != null) return;
    _wait = Timer(const Duration(minutes: 1), () {
      if (_wanted && _load == null) _begin();
    });
  }

  void _pause() {
    _load?.cancel().ignore();
    _load = null;
    if (ref.mounted) state = NaturalLoad(here: naturalModel.here);
  }

  /// Somebody wants it now.
  void get() {
    ref.read(settingsProvider.notifier).put(_no, false);
    _asked = true;
    if (_load == null) _begin();
  }

  void stop() {
    ref.read(settingsProvider.notifier).put(_no, true);
    _asked = false;
    _pause();
  }

  Future<void> remove() async {
    ref.read(settingsProvider.notifier).put(_no, true);
    ref.read(voiceProvider).forget();
    await naturalModel.remove();
    if (ref.mounted) state = const NaturalLoad();
  }

  void _begin() {
    state = const NaturalLoad(far: 0);
    _load = naturalModel
        .load(ref.read(clientProvider), calm: _asked ? null : _calm)
        .listen(
          (x) => state = NaturalLoad(far: x),
          onError: (Object e) {
            Log.warn('voice', e);
            _load = null;
            state = NaturalLoad(failure: AppFailure.of(e));
          },
          onDone: () {
            _load = null;
            if (!ref.mounted || state.failure != null) return;
            ref.read(voiceProvider).forget();
            state = NaturalLoad(here: naturalModel.here);
          },
          cancelOnError: true,
        );
  }

  /// The map goes first.
  Future<void> _calm() async {
    final open = ref.read(onlinePiecesProvider).open;
    for (var i = 0; i < 600 && open.value > 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }
}
