import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/hours.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/hours.dart';
import '../core/picture_words.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/words/words.dart';
import 'read_hours.dart';

/// Whether what you change goes to OpenStreetMap, where every map in the world takes it from.
const forEverybody = Setting('fix.everybody', true);

class ForEverybody extends ConsumerWidget {
  const ForEverybody({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => YfCard.rows([
    YfSwitchRow(
      icon: Ph.globe,
      title: w('Tell OpenStreetMap too'),
      detail: ref.watch(setting(forEverybody))
          ? w('The words and the place are public, your name is not. Somebody checks it, then every map has it')
          : w('It stays on your own map only'),
      value: ref.watch(setting(forEverybody)),
      onChanged: (x) => ref.read(settingsProvider.notifier).put(forEverybody, x),
    ),
  ]);
}

/// Hours, written or read from a photo of the sign, with the days that come out of them to check.
class HoursField extends StatefulWidget {
  const HoursField({super.key, required this.at, required this.onHours, this.start = ''});
  final Point at;
  final String start;

  /// The hours as the map writes them, null while nobody can read them.
  final void Function(String? hours) onHours;
  @override
  State<HoursField> createState() => _HoursFieldState();
}

class _HoursFieldState extends State<HoursField> {
  late final _text = TextEditingController(text: widget.start);
  String? _hours;
  bool _busy = false;
  AppFailure? _failure;

  @override
  void initState() {
    super.initState();
    _hours = _read(widget.start);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String? _read(String t) {
    if (t.trim().isEmpty) return null;
    // Whoever knows the way of the map writes it right away.
    for (final x in [hoursFromWords(t), t.trim()]) {
      if (x != null && OpenHours.of(x, widget.at.$1, widget.at.$2) != null) return x;
    }
    return null;
  }

  void _changed(String t) {
    setState(() {
      _hours = _read(t);
      _failure = null;
    });
    widget.onHours(_hours);
  }

  Future<void> _photo() async {
    try {
      final String? path;
      if (Platform.isAndroid || Platform.isIOS) {
        path = (await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2400))?.path;
      } else {
        path = (await FilePicker.pickFiles(type: FileType.image)).firstOrNull?.path;
      }
      if (path == null || !mounted) return;
      setState(() => _busy = true);
      final words = await wordsIn(path);
      if (!mounted) return;
      final h = hoursFromWords(words);
      if (h == null) throw AppFailure('no-hours', w('No hours were read. Go closer, or write them here.'));
      _text.text = h;
      _changed(h);
    } on Object catch (e) {
      if (mounted) setState(() => _failure = AppFailure.of(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => Consumer(
    builder: (context, ref, _) {
      final p = context.yf, a = ref.watch(amountsProvider);
      final h = _hours == null ? null : OpenHours.of(_hours!, widget.at.$1, widget.at.$2);
      final now = Clock.unix, z = OpenHours.zone(widget.at.$1, widget.at.$2, now);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          YfField(
            controller: _text,
            hint: w('Mon to Fri 9 am to 6 pm, Sun closed'),
            icon: Ph.clock,
            onChanged: _changed,
            trailing: YfIconButton(icon: Ph.camera, label: w('Read a photo of the sign'), onTap: _busy ? null : _photo),
          ),
          if (_busy) Text(w('Reading the sign …'), style: YfType.body.copyWith(color: p.inkSoft)),
          if (_failure != null) Text(_failure!.say, style: YfType.body.copyWith(color: p.inkSoft)),
          if (_text.text.trim().isNotEmpty && h == null && !_busy && _failure == null)
            Text(
              w('yfgo cannot read these hours yet. Write them like this: Mon to Sat 9 am to 6 pm.'),
              style: YfType.body.copyWith(color: p.inkSoft),
            ),
          if (h != null)
            for (final d in h.days(
              from: yfDateAt(lon: widget.at.$1, lat: widget.at.$2, when: now),
              many: 7,
            ))
              MergeSemantics(
                child: Row(
                  children: [
                    Expanded(
                      child: Text(OpenHours.weekday((d.date + 3) % 7), style: YfType.body.copyWith(color: p.inkSoft)),
                    ),
                    Text(
                      d.spans.isEmpty
                          ? w('Closed')
                          : [for (final s in d.spans) '${a.hour(s.from, zone: z)} - ${a.hour(s.to, zone: z)}']
                                .join(', '),
                      style: YfType.strong.copyWith(color: p.ink),
                    ),
                  ],
                ),
              ),
        ],
      );
    },
  );
}

/// Kinds that people add most, then all that fit the words.
const usualKinds = [
  'restaurant', 'cafe', 'tea', 'fast_food', 'convenience', 'pharmacy', 'doctor', 'atm', 'hairdresser', 'tailor', //
  'mobile_phone', 'car_repair', 'temple', 'school', 'toilets', 'water', 'parking', 'charging', 'bus_stop', 'shop',
];
