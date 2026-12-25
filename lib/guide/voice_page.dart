import 'dart:io';

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/net/client.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/tell.dart';
import '../core/words/words.dart';
import 'guide_service.dart';
import 'pause.dart';
import 'voice.dart';
import 'voices.dart';

/// Who speaks, how much, in which language, and what is warned of.
class VoicePage extends ConsumerStatefulWidget {
  const VoicePage({super.key});
  @override
  ConsumerState<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends ConsumerState<VoicePage> {
  /// A sentence from guidance itself, so that one hears what one gets.
  void _try() => ref.read(voiceProvider).words(_sample[talkLanguage(ref.read(settingsProvider))] ?? _sample['en']!);

  static const _sample = {
    'en': 'In 200 metres, turn left.',
    'hi': '200 मीटर में बाएँ मुड़ें।',
    'de': 'In 200 Metern links abbiegen.',
    'fr': 'Dans 200 mètres, tournez à gauche.',
    'es': 'En 200 metros, gire a la izquierda.',
    'it': 'Tra 200 metri, gira a sinistra.',
    'nl': 'Over 200 meter linksaf.',
    'pl': 'Za 200 metrów skręć w lewo.',
    'pt': 'Em 200 metros, vire à esquerda.',
    'ru': 'Через 200 метров поверните налево.',
    'tr': '200 metre sonra sola dönün.',
    'uk': 'Через 200 метрів поверніть ліворуч.',
    'vi': 'Còn 200 mét, rẽ trái.',
    'zh': '前方200米左转。',
    'ar': 'بعد 200 متر، انعطف يسارًا.',
    'id': 'Dalam 200 meter, belok kiri.',
    'ja': '200メートル先、左方向です。',
    'ko': '200미터 앞에서 좌회전하세요.',
    'bn': '200 মিটার পরে বাঁ দিকে ঘুরুন।',
    'ta': '200 மீட்டரில் இடப்புறம் திரும்புங்கள்.',
    'te': '200 మీటర్లలో ఎడమవైపు తిరగండి.',
    'mr': '200 मीटरवर डावीकडे वळा.',
    'gu': '200 મીટરમાં ડાબે વળો.',
    'pa': '200 ਮੀਟਰ ਵਿੱਚ ਖੱਬੇ ਮੁੜੋ।',
    'ur': '200 میٹر میں بائیں مڑیں۔',
    'th': 'อีก 200 เมตร เลี้ยวซ้าย',
  };

  @override
  Widget build(BuildContext context) {
    final p = context.yf, s = ref.read(settingsProvider.notifier), all = ref.watch(settingsProvider);
    final speaker = ref.watch(setting(speakerSetting)), level = ref.watch(setting(levelSetting));
    final language = talkLanguage(all), m = ref.watch(amountsProvider);
    final speaks = naturalLanguages.contains(language), load = ref.watch(naturalLoadProvider);
    final here = load.here, loading = load.far != null;
    ref.listen(naturalLoadProvider.select((l) => l.here), (_, on) {
      if (on && speaker == 'natural') _try();
    });
    return MapPage(
      head: PageTop(
        w('Voice'),
        actions: [
          if (speaker != 'silent' && speaker != 'sounds')
            YfIconButton(icon: Ph.speakerHigh, label: w('Hear it'), onTap: _try),
        ],
      ),
      children: [
        YfCard.rows([
          for (final (id, icon, title, about) in [
            ('natural', Ph.waveform, w('Natural voice'), w('Sounds like a person, made on this device')),
            ('system', Ph.speakerHigh, w('Voice of the system'), w('It is there at once, in many languages')),
            ('sounds', Ph.bell, w('Sounds only'), w('Down for left, up for right')),
            ('silent', Ph.speakerSlash, w('Silent'), w('Only what you see and feel')),
          ])
            YfRow(
              icon: icon,
              title: title,
              detail: about,
              trailing: speaker == id ? Icon(Ph.check, color: p.accentText, size: 20) : const SizedBox.shrink(),
              onTap: () {
                s.put(speakerSetting, id);
                if (id == 'system' || (id == 'natural' && here && speaks)) _try();
              },
            ),
        ]),
        if (speaker == 'natural') ...[
          if (!speaks)
            Text(
              w('There is no natural voice for this language yet. The one of the system speaks.'),
              style: YfType.body.copyWith(color: p.inkSoft),
            )
          else ...[
            YfCard.rows([
              YfRow(
                icon: Ph.userSound,
                title: w('Ten voices, 17 languages'),
                detail: here
                    ? w('On this device')
                    : loading
                    ? w('{n}% loaded', {'n': (load.far! * 100).round()})
                    : load.failure != null
                    ? load.failure!.say
                    : w('Load {size} once', {'size': m.bytes(naturalModel.bytes)}),
                trailing: here
                    ? YfIconButton(
                        icon: Ph.trash,
                        label: w('Remove the natural voice'),
                        onTap: () => ref.read(naturalLoadProvider.notifier).remove().ignore(),
                      )
                    : loading
                    ? YfIconButton(
                        icon: Ph.pause,
                        label: w('Stop loading'),
                        onTap: ref.read(naturalLoadProvider.notifier).stop,
                      )
                    : Icon(Ph.downloadSimple, size: 20, color: p.accentText),
                onTap: here
                    ? _try
                    : loading
                    ? null
                    : ref.read(naturalLoadProvider.notifier).get,
              ),
            ]),
            if (here) ...[
              YfChips<int>(
                value: ref.watch(setting(naturalSetting)),
                choices: [
                  for (var i = 0; i < naturalCount; i++) YfChoice(i, w('Voice {n}', {'n': i + 1})),
                ],
                onChanged: (x) {
                  s.put(naturalSetting, x);
                  _try();
                },
              ),
              Text(w('Voices 1 to 5 are higher, 6 to 10 lower.'), style: YfType.caption.copyWith(color: p.inkSoft)),
            ] else
              Text(
                w('Until it is loaded the voice of the system speaks.'),
                style: YfType.caption.copyWith(color: p.inkSoft),
              ),
          ],
        ],
        YfSection(w('How much')),
        YfChips<String>(
          value: level,
          choices: [
            YfChoice('all', w('Everything')),
            YfChoice('less', w('Each turn once')),
            YfChoice('alerts', w('Only warnings')),
            YfChoice('nothing', w('Nothing')),
          ],
          onChanged: (x) => s.put(levelSetting, x),
        ),
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.musicNotes,
            title: w('Only warnings while music plays'),
            value: ref.watch(setting(musicSetting)),
            onChanged: (x) => s.put(musicSetting, x),
          ),
          YfSwitchRow(
            icon: Ph.warning,
            title: w('Cameras, bumps, schools, bends'),
            detail: w('Not where the law forbids it'),
            value: ref.watch(setting(alertsSetting)),
            onChanged: (x) => s.put(alertsSetting, x),
          ),
          YfSwitchRow(
            icon: Ph.gauge,
            title: w('Knock when I am too fast'),
            value: ref.watch(setting(tooFastSetting)),
            onChanged: (x) => s.put(tooFastSetting, x),
          ),
          YfSwitchRow(
            icon: Ph.vibrate,
            title: w('Knock before turns in the car, too'),
            detail: w('Once for left, twice for right. On foot it always does.'),
            value: ref.watch(setting(knockSetting)),
            onChanged: (x) => s.put(knockSetting, x),
          ),
          if (Platform.isAndroid || Platform.isIOS)
            YfSwitchRow(
              icon: Ph.watch,
              title: w('Turns on the watch and the lock screen'),
              detail: w('A quiet notice before each turn, one knock for left and two for right'),
              value: ref.watch(setting(watchSetting)),
              onChanged: (x) async {
                if (x && !await Tell.ask()) return;
                s.put(watchSetting, x);
              },
            ),
          YfSwitchRow(
            icon: Ph.coffee,
            title: w('Propose a break after two hours'),
            value: ref.watch(setting(pauseSetting)) > 0,
            onChanged: (x) => s.put(pauseSetting, x ? 120 : 0),
          ),
        ]),
        YfSection(w('Language of the voice')),
        YfChips<String>(
          value: ref.watch(setting(voiceLanguage)),
          choices: [
            YfChoice('', w('Like the app')),
            for (final l in talkLanguages) YfChoice(l, Words.languages[l] ?? '한국어'),
          ],
          onChanged: (x) {
            s.put(voiceLanguage, x);
            _try();
          },
        ),
      ],
    );
  }
}
