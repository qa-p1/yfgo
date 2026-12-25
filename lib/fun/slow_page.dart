import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/area.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../world/sizes.dart';

/// Flies along the border of a country, slowly, while you drink tea. Borders are on the device, so it works without internet, with
/// the map that is there.
class SlowPage extends ConsumerStatefulWidget {
  const SlowPage({super.key});
  @override
  ConsumerState<SlowPage> createState() => _SlowPageState();
}

class _SlowPageState extends ConsumerState<SlowPage> with OnMap {
  final _words = TextEditingController();
  List<YfLand> _found = const [];
  YfLand? _land;
  List<Point> _line = const [];
  double _gone = 0, _speed = 1, _whole = 0;
  bool _runs = false;
  Timer? _timer;

  static const _step = Duration(milliseconds: 1000);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _pick('IN') : null);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _words.dispose();
    if (_runs) WakelockPlus.disable().ignore();
    super.dispose();
  }

  Future<void> _find(String t) async {
    final lands = await ref.read(landsProvider.future);
    final l = t.trim().isEmpty ? const <YfLand>[] : await lands.find(words: t, language: Words.language, most: 6);
    if (mounted && t == _words.text) setState(() => _found = l);
  }

  Future<void> _pick(String code) async {
    final lands = await ref.read(landsProvider.future), shape = await lands.shape(code: code);
    final l = await lands.list(language: Words.language, country: code.contains('-') ? code.split('-').first : null);
    if (!mounted || shape == null) return;
    // The longest ring is the land itself, the others are islands.
    final rings = shape.rings()..sort((a, b) => b.length.compareTo(a.length));
    if (rings.isEmpty) return;
    FocusScope.of(context).unfocus();
    var whole = 0.0;
    final line = rings.first;
    for (var i = 1; i < line.length; i++) {
      whole += metresBetween(line[i - 1], line[i]);
    }
    setState(() {
      _land = l.where((x) => x.code == code).firstOrNull;
      _line = line;
      _whole = whole;
      _gone = 0;
      _found = const [];
      _words.clear();
    });
    redraw();
    if (_runs) return;
    unawaited(hands.fit(line));
  }

  Point _at(double metres) {
    var left = metres % _whole;
    for (var i = 1; i < _line.length; i++) {
      final d = metresBetween(_line[i - 1], _line[i]);
      if (left <= d && d > 0) {
        final t = left / d, a = _line[i - 1], b = _line[i];
        return (a.$1 + (b.$1 - a.$1) * t, a.$2 + (b.$2 - a.$2) * t);
      }
      left -= d;
    }
    return _line.last;
  }

  void _go() {
    setState(() => _runs = !_runs);
    (_runs ? WakelockPlus.enable() : WakelockPlus.disable())
        .catchError((Object e) => Log.say('awake', '${e.runtimeType}'))
        .ignore();
    _timer?.cancel();
    if (!_runs) return;
    hands.fly(_at(_gone), zoom: 9.5, pitch: 50, bearing: bearingTo(_at(_gone), _at(_gone + 15000)));
    _timer = Timer(const Duration(milliseconds: 1600), () {
      _timer = Timer.periodic(_step, (_) => _on());
      _on();
    });
  }

  double _bearing = 0;
  void _on() {
    if (!mounted || !onTop || _line.length < 3) return;
    // About an hour around India at the usual speed.
    _gone += 3200 * _speed;
    if (_gone > _whole) _gone -= _whole;
    final to = _at(_gone), want = bearingTo(to, _at(_gone + 18000));
    _bearing = (_bearing + ((want - _bearing + 540) % 360 - 180) * 0.12) % 360;
    hands.glide(to, zoom: 9.5, pitch: 50, bearing: _bearing, time: _step.inMilliseconds + 60);
    if ((_gone / 3200).round() % 5 == 0) setState(() {});
  }

  @override
  List<String> get overlays => const ['lines'];
  @override
  void drawOnMap() => hands.put(
    'lines',
    collection([
      if (_line.length > 2) lineOf(_line, const {'w': 3, 'o': 0.7}),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider);
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Slow travel')),
          Text(
            _land == null
                ? ''
                : w('Around {land}, {done} of {all}', {
                    'land': _land!.name,
                    'done': a.way(_gone),
                    'all': a.way(_whole),
                  }),
            style: YfType.strong.copyWith(color: p.inkSoft),
          ),
        ],
      ),
      bottom: YfPrimaryButton(
        label: _runs ? w('Rest here') : w('Fly slowly'),
        icon: _runs ? PhFill.pause : PhFill.play,
        onTap: _line.length < 3 ? null : _go,
      ),
      children: [
        YfField(controller: _words, hint: w('Another country or state'), icon: Ph.magnifyingGlass, onChanged: _find),
        if (_found.isNotEmpty)
          RowsCard([
            for (final l in _found)
              PlainRow(
                lead: const YfBadge(Ph.flag),
                title: PlainRow.titleText(context, l.name),
                onTap: () => _pick(l.code),
              ),
          ]),
        YfChips<double>(
          value: _speed,
          choices: [YfChoice(0.5, w('A cup of tea')), YfChoice(1, w('Slow')), YfChoice(3, w('A little faster'))],
          onChanged: (x) => setState(() => _speed = x),
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(YfRadii.pill),
          child: LinearProgressIndicator(
            value: _whole == 0 ? 0 : math.min(1, _gone / _whole),
            minHeight: 6,
            color: p.accent,
            backgroundColor: p.raised,
          ),
        ),
      ],
    );
  }
}
