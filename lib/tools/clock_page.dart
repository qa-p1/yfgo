import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/clock.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../search/search.dart';
import 'from_here.dart';

const _places = Setting<List<Object?>>('tools.clocks', []);

/// Hours of the day in which somebody is glad about a call: 8 to 21.
bool goodHour(int hour) => hour >= 8 && hour < 21;

/// The hours of today in which it is a good hour at every one of these places, by the clock of the first.
List<int> goodHours(List<int> offsets) => [
  for (var h = 0; h < 24; h++)
    if (offsets.every((o) => goodHour(((h * 3600 - offsets.first + o) ~/ 3600) % 24))) h,
];

/// The clock at any place, and a good hour to call.
class ClockPage extends ConsumerStatefulWidget {
  const ClockPage({super.key, this.spot});
  final Spot? spot;
  @override
  ConsumerState<ClockPage> createState() => _ClockPageState();
}

class _ClockPageState extends ConsumerState<ClockPage> {
  late final Spot _here = startOf(ref, null);

  /// Hours from now that the person slides to.
  double _later = 0;

  List<Spot> get _kept => [
    for (final j in ref.read(settingsProvider.notifier).get(_places))
      if (j is Map) Spot.fromJson(j.cast<String, Object?>()),
  ];

  void _put(List<Spot> l) => ref.read(settingsProvider.notifier).put(_places, [for (final s in l) s.toJson()]);

  @override
  void initState() {
    super.initState();
    final s = widget.spot;
    if (s != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_kept.any((x) => x.same(s))) _put([..._kept, s]);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(setting(_places));
    final p = context.yf, a = ref.watch(amountsProvider), when = Clock.unix + (_later * 3600).round();
    int offset(Spot s) => yfZone(lon: s.at.$1, lat: s.at.$2, when: when).offset;
    final all = [_here, ..._kept], offsets = [for (final s in all) offset(s)];
    final good = goodHours(offsets);
    String hours(int h) => a.hour(h * 3600, zone: 0);
    return MapPage(
      head: PageTop(
        w('World clock'),
        actions: [
          YfIconButton(
            icon: Ph.plus,
            label: w('Add a place'),
            onTap: () async {
              final s = await Search.pick(context, title: w('The clock of which place?'));
              if (s != null && mounted && !_kept.any((x) => x.same(s))) _put([..._kept, s]);
            },
          ),
        ],
      ),
      children: [
        YfCard.rows([
          for (final (i, s) in all.indexed)
            YfRow(
              icon: goodHour((when + offsets[i]) ~/ 3600 % 24) ? Ph.sun : Ph.moon,
              title: '${a.hour(when, zone: offsets[i])}  ${s.title}',
              detail: [
                a.day(when, zone: offsets[i]),
                if (i > 0)
                  switch ((offsets[i] - offsets.first) / 3600) {
                    0 => w('the same time as here'),
                    > 0 && final d => w('{n} hours ahead', {'n': a.number(d, d == d.roundToDouble() ? 0 : 1)}),
                    final d => w('{n} hours behind', {'n': a.number(-d, d == d.roundToDouble() ? 0 : 1)}),
                  },
              ].join(', '),
              trailing: i == 0
                  ? const SizedBox.shrink()
                  : YfIconButton(
                      icon: Ph.trash,
                      label: w('Take it away'),
                      onTap: () => _put([
                        for (final x in _kept)
                          if (!x.same(s)) x,
                      ]),
                    ),
            ),
        ]),
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              Text(
                _later == 0
                    ? w('Now')
                    : w('In {n} hours', {'n': a.number(_later, _later == _later.roundToDouble() ? 0 : 1)}),
                style: YfType.strong.copyWith(color: p.ink),
              ),
              Semantics(
                label: w('Another hour'),
                child: Slider(value: _later, max: 24, divisions: 48, onChanged: (x) => setState(() => _later = x)),
              ),
            ],
          ),
        ),
        if (all.length > 1)
          Text(
            good.isEmpty
                ? w('There is no hour at which it is day for everybody. One of you gets up early.')
                : w('A good time to call, by your clock: {a} to {b}.', {
                    'a': hours(good.first),
                    'b': hours(_end(good)),
                  }),
            style: YfType.body.copyWith(color: p.ink),
          )
        else
          Text(
            w('Add a place, and yfgo says when it is a good time to call there.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
      ],
    );
  }

  /// The end of the first run of hours.
  static int _end(List<int> l) {
    var e = l.first;
    while (l.contains(e + 1)) {
      e++;
    }
    return e + 1;
  }
}
