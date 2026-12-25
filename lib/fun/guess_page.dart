import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/errors.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/winds.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/looks/look.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../world/drawing.dart' show Drawing;
import 'cities.dart';

/// The day of the last game, how many in a row, and how many tries each win took.
const _won = Setting<Map<String, Object?>>('fun.guess', {});

/// The number of the city of a day. Neighbouring days are far apart, and all come before one comes again.
int cityOfDay(int day) => (day * 37 + 11) % guessCities.length;

/// The streets of a city without any name. Five guesses, and each one says how far away it is.
class GuessPage extends ConsumerStatefulWidget {
  const GuessPage({super.key});
  @override
  ConsumerState<GuessPage> createState() => _GuessPageState();
}

class _GuessPageState extends ConsumerState<GuessPage> with OnMap {
  static const most = 5;
  final _text = TextEditingController();
  late int _day = Clock.now().difference(DateTime(2026)).inDays;
  bool _daily = true;
  final _tries = <(String, String, Point)>[];
  Drawing? _d;
  AppFailure? _failure;

  (String, String, Point) get _city => guessCities[cityOfDay(_day)];
  bool get _right => _tries.isNotEmpty && _tries.last == _city;
  bool get _over => _right || _tries.length >= most;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _bring() : null);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _bring() async {
    setState(() {
      _d = null;
      _failure = null;
    });
    final day = _day;
    try {
      final d = await Drawing.bring(_city.$3, 5200, 1);
      if (mounted && day == _day) setState(() => _d = d);
    } on Object catch (e) {
      if (mounted && day == _day) setState(() => _failure = AppFailure.of(e));
    }
  }

  @override
  List<String> get overlays => const ['pins'];

  @override
  void drawOnMap() {
    hands.mark([
      for (final (i, c) in _tries.indexed) Pin(c.$3, icon: '${i + 1}', text: c.$1),
      if (_over) Pin(_city.$3, icon: 'flag', text: _city.$1),
    ]);
  }

  void _try((String, String, Point) c) {
    _text.clear();
    FocusScope.of(context).unfocus();
    setState(() => _tries.add(c));
    redraw();
    if (_over) {
      hands.fly(_city.$3, zoom: 12);
      if (_daily) {
        final s = ref.read(settingsProvider.notifier), old = s.get(_won);
        if (old['day'] != _day) {
          final row = _right ? (old['day'] == _day - 1 ? ((old['row'] as num?)?.toInt() ?? 0) : 0) + 1 : 0;
          s.put(_won, {'day': _day, 'row': row, 'won': ((old['won'] as num?)?.toInt() ?? 0) + (_right ? 1 : 0)});
        }
      }
    } else {
      hands.fit([for (final t in _tries) t.$3], most: 5);
    }
  }

  void _again() {
    setState(() {
      _daily = false;
      _day = _day * 13 + Clock.unix % 997 + 1;
      _tries.clear();
    });
    redraw();
    _bring();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf,
        a = ref.watch(amountsProvider),
        q = _text.text.trim().toLowerCase(),
        won = ref.watch(setting(_won));
    final fits = q.isEmpty
        ? const <(String, String, Point)>[]
        : [
            for (final c in guessCities)
              if (!_tries.contains(c) && (c.$1.toLowerCase().startsWith(q) || c.$2.toLowerCase().startsWith(q))) c,
          ];
    final row = (won['row'] as num?)?.toInt() ?? 0;
    return MapPage(
      rest: SheetRest.full,
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Guess the city')),
          Text(
            _over
                ? _right
                      ? wn(_tries.length, 'Right at the first try: {city}', 'Right after {n} tries: {city}', {
                          'city': _city.$1,
                        })
                      : w('It is {city}, {country}', {'city': _city.$1, 'country': _city.$2})
                : _tries.isEmpty
                ? w('These are its streets. You have five guesses.')
                : wn(most - _tries.length, 'One guess left', '{n} guesses left'),
            style: YfType.strong.copyWith(color: p.ink),
          ),
        ],
      ),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: AspectRatio(
              aspectRatio: 1,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(YfRadii.card),
                child: _d == null
                    ? ColoredBox(
                        color: p.raised,
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Text(
                              _failure == null ? w('Drawing the streets …') : w('This city needs the internet once.'),
                              textAlign: TextAlign.center,
                              style: YfType.body.copyWith(color: p.inkSoft),
                            ),
                          ),
                        ),
                      )
                    : RepaintBoundary(
                        child: CustomPaint(painter: _Streets(_d!, Theme.of(context).brightness == Brightness.dark)),
                      ),
              ),
            ),
          ),
        ),
        if (_failure != null) YfQuietButton(label: w('Try again'), onPage: true, onTap: _bring),
        if (!_over) ...[
          YfField(
            controller: _text,
            hint: w('Which city is it?'),
            icon: Ph.magnifyingGlass,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => fits.length == 1 ? _try(fits.single) : null,
          ),
          if (fits.isNotEmpty)
            YfCard.rows([
              for (final c in fits.take(6)) YfRow(icon: Ph.buildings, title: c.$1, detail: c.$2, onTap: () => _try(c)),
            ])
          else if (q.isNotEmpty)
            Text(
              w('Not one of the cities here. Try its name in English.'),
              style: YfType.body.copyWith(color: p.inkSoft),
            ),
        ],
        if (_tries.isNotEmpty)
          RowsCard([
            for (final (i, c) in _tries.indexed)
              PlainRow(
                lead: YfBadge(c == _city ? Ph.check : Ph.x),
                title: PlainRow.titleText(context, '${i + 1}. ${c.$1}'),
                under: c == _city
                    ? null
                    : PlainRow.underText(
                        context,
                        w('It lies {way} to the {wind}', {
                          'way': a.way(metresBetween(c.$3, _city.$3)),
                          'wind': wind(bearingTo(c.$3, _city.$3)),
                        }),
                      ),
              ),
          ]),
        if (_over) YfPrimaryButton(label: w('Another city'), icon: Ph.shuffle, onTap: _again),
        if (_over && _daily && row > 1)
          Text(w('{n} days in a row', {'n': row}), style: YfType.strong.copyWith(color: p.ink)),
        if (_over && _daily) Text(w('A new one comes tomorrow.'), style: YfType.caption.copyWith(color: p.inkSoft)),
      ],
    );
  }
}

class _Streets extends CustomPainter {
  const _Streets(this.d, this.dark);
  final Drawing d;
  final bool dark;
  @override
  void paint(Canvas c, Size s) {
    c.scale(s.width);
    d.paint(c, dark ? Look.night : Look.calm, paths: false);
  }

  @override
  bool shouldRepaint(_Streets o) => o.d != d || o.dark != dark;
}
