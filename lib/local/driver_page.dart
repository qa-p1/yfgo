import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/speak.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../world/area_online.dart';

/// The languages of a country in which a driver reads, the most usual first. Where a country is missing the local name is shown.
const _speaks = {
  'IN': ['hi', 'en'],
  'NP': ['ne'],
  'BD': ['bn'],
  'PK': ['ur'],
  'LK': ['si', 'ta'],
  'CN': ['zh'],
  'TW': ['zh'],
  'JP': ['ja'], //
  'KR': ['ko'],
  'TH': ['th'],
  'VN': ['vi'],
  'ID': ['id'],
  'MY': ['ms'],
  'RU': ['ru'],
  'UA': ['uk'],
  'GR': ['el'],
  'TR': ['tr'],
  'IR': ['fa'],
  'IL': ['he'],
  'EG': ['ar'],
  'AE': ['ar', 'en'],
  'SA': ['ar'],
  'MA': ['ar', 'fr'],
  'DE': ['de'],
  'AT': ['de'],
  'FR': ['fr'], 'ES': ['es'], 'MX': ['es'], 'IT': ['it'], 'PT': ['pt'], 'BR': ['pt'], 'PL': ['pl'], 'NL': ['nl'],
};

/// "Take me to" in the language of the driver.
const _please = {
  'hi': 'कृपया मुझे यहाँ ले चलिए',
  'en': 'Please take me here',
  'ne': 'कृपया मलाई यहाँ लैजानुहोस्',
  'bn': 'দয়া করে আমাকে এখানে নিয়ে যান', //
  'ur': 'براہ کرم مجھے یہاں لے چلیں',
  'ta': 'தயவுசெய்து என்னை இங்கே அழைத்துச் செல்லுங்கள்',
  'zh': '请带我去这里',
  'ja': 'ここまでお願いします',
  'ko': '여기로 가 주세요', 'th': 'กรุณาพาฉันไปที่นี่', 'vi': 'Vui lòng đưa tôi đến đây', 'id': 'Tolong antar saya ke sini',
  'ms': 'Tolong bawa saya ke sini', 'ru': 'Пожалуйста, отвезите меня сюда', 'uk': 'Будь ласка, відвезіть мене сюди',
  'el': 'Παρακαλώ πηγαίνετέ με εδώ',
  'tr': 'Lütfen beni buraya götürün',
  'fa': 'لطفاً مرا به اینجا ببرید',
  'he': 'בבקשה קחו אותי לכאן',
  'ar': 'من فضلك خذني إلى هنا', 'fr': "Emmenez-moi ici, s'il vous plaît", 'de': 'Bitte bringen Sie mich hierhin',
  'es': 'Por favor, lléveme aquí',
  'it': 'Per favore, mi porti qui',
  'pt': 'Por favor, leve-me aqui',
  'pl': 'Proszę mnie tu zawieźć',
  'nl': 'Breng mij hierheen alstublieft',
};

/// The languages for a place, by its country.
List<String> driverLanguages(String country) => [
  ...?_speaks[country],
  if (!(_speaks[country]?.contains('en') ?? false)) 'en',
];

/// The address in large local letters, to hold up in a taxi or an auto.
class DriverPage extends ConsumerStatefulWidget {
  const DriverPage({super.key, required this.spot});
  final Spot spot;
  @override
  ConsumerState<DriverPage> createState() => _DriverPageState();
}

class _DriverPageState extends ConsumerState<DriverPage> {
  late final String _country = yfZone(lon: widget.spot.at.$1, lat: widget.spot.at.$2, when: Clock.unix).country;
  late final List<String> _all = driverLanguages(_country);
  late String _language = _all.first;
  YfAddress? _address;

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable().ignore();
    WidgetsBinding.instance.addPostFrameCallback((_) => _where());
  }

  @override
  void dispose() {
    WakelockPlus.disable().ignore();
    Speak.stop().ignore();
    super.dispose();
  }

  Future<void> _where() async {
    try {
      final i = await ref.read(areaOnlineProvider).index(widget.spot.at);
      final a = await i?.at(lon: widget.spot.at.$1, lat: widget.spot.at.$2);
      if (mounted) setState(() => _address = a);
    } on Object {
      // The name alone is enough.
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, s = widget.spot;
    // The local name is what stands on the house. In the language of the driver when the map has it.
    final name = s.names[_language] ?? (s.name.isNotEmpty ? s.name : s.title);
    final other = s.names['en'] ?? (Words.language == _language ? null : s.names[Words.language]);
    final where = _address?.line ?? [s.street, s.area].where((x) => x.isNotEmpty).join(', ');
    final code = _country == 'IN' ? yfWriteCode(lon: s.at.$1, lat: s.at.$2, form: YfForm.digipin) : '';
    // The largest contrast there is, in the sun and at night: ink on the ground, turned round.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: ColoredBox(
        color: p.ink,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    YfIconButton(icon: Ph.x, label: w('Close'), onTap: () => Navigator.of(context).pop()),
                    const Spacer(),
                    YfIconButton(
                      icon: Ph.speakerHigh,
                      label: w('Say it'),
                      onTap: () => Speak.say('${_please[_language] ?? ''}. $name', language: _language),
                    ),
                  ],
                ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 18,
                        children: [
                          Text(
                            _please[_language] ?? _please['en']!,
                            textAlign: TextAlign.center,
                            style: YfType.heading.copyWith(color: p.bg.withValues(alpha: 0.7)),
                          ),
                          Text(
                            name,
                            textAlign: TextAlign.center,
                            style: YfType.headline.copyWith(
                              color: p.bg,
                              fontSize: name.characters.length < 18
                                  ? 58
                                  : name.characters.length < 40
                                  ? 42
                                  : 32,
                              height: 1.15,
                            ),
                          ),
                          if (other != null && other != name)
                            Text(
                              other,
                              textAlign: TextAlign.center,
                              style: YfType.heading.copyWith(color: p.bg, fontSize: 24),
                            ),
                          if (where.isNotEmpty)
                            Text(
                              where,
                              textAlign: TextAlign.center,
                              style: YfType.body.copyWith(color: p.bg, fontSize: 24, height: 1.3),
                            ),
                          if (code.isNotEmpty)
                            Text(
                              'DIGIPIN $code',
                              textAlign: TextAlign.center,
                              style: YfType.strong.copyWith(color: p.bg.withValues(alpha: 0.7), fontSize: 18),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_all.length > 1)
                  Center(
                    child: YfChips<String>(
                      value: _language,
                      choices: [for (final l in _all) YfChoice(l, l.toUpperCase())],
                      onChanged: (x) => setState(() => _language = x),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
