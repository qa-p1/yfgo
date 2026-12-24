import '../core/models.dart';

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
