import '../core/models.dart';

/// A natural voice that runs on the device. Piper voices, packed by the makers of sherpa-onnx. All free, see docs/sources.md.
class NaturalVoice {
  const NaturalVoice(this.language, this.id, this.name, this.bytes);
  final String language, id, name;
  final int bytes;

  Model get model => Model(
    id: 'voice-$id',
    from: Uri.parse('https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/vits-piper-$id.tar.bz2'),
    bytes: bytes,
    wants: const ['.onnx', 'tokens.txt', 'espeak-ng-data/', 'MODEL_CARD'],
  );
}

/// One for each language that has one. The sizes were asked of the server on 24 December 2026.
const naturalVoices = [
  NaturalVoice('en', 'en_US-amy-low', 'Amy', 67095344),
  NaturalVoice('en', 'en_US-lessac-medium', 'Lessac', 67230653),
  NaturalVoice('en', 'en_GB-alba-medium', 'Alba', 67212349),
  NaturalVoice('hi', 'hi_IN-pratham-medium', 'Pratham', 67238438),
  NaturalVoice('hi', 'hi_IN-priyamvada-medium', 'Priyamvada', 67240610),
  NaturalVoice('de', 'de_DE-thorsten-medium', 'Thorsten', 67214254),
  NaturalVoice('fr', 'fr_FR-siwis-medium', 'Siwis', 67207459),
  NaturalVoice('es', 'es_ES-davefx-medium', 'Davefx', 67184952),
  NaturalVoice('it', 'it_IT-paola-medium', 'Paola', 67221173),
  NaturalVoice('nl', 'nl_NL-pim-medium', 'Pim', 67240538),
  NaturalVoice('nl', 'nl_NL-ronnie-medium', 'Ronnie', 67194164),
  NaturalVoice('pl', 'pl_PL-gosia-medium', 'Gosia', 67211182),
  NaturalVoice('pt', 'pt_BR-faber-medium', 'Faber', 67183065),
  NaturalVoice('ru', 'ru_RU-irina-medium', 'Irina', 67153308),
  NaturalVoice('tr', 'tr_TR-dfki-medium', 'Dfki', 67201221),
  NaturalVoice('uk', 'uk_UA-ukrainian_tts-medium', 'Lada', 80355083),
  NaturalVoice('vi', 'vi_VN-vais1000-medium', 'Vais', 67154040),
  NaturalVoice('zh', 'zh_CN-huayan-medium', 'Huayan', 67255926),
  NaturalVoice('ar', 'ar_JO-kareem-medium', 'Kareem', 67177830),
  NaturalVoice('id', 'id_ID-news_tts-medium', 'News', 67243848),
];
