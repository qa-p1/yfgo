import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/visits.dart';
import '../core/errors.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import 'diary.dart';

/// A visit with its place and its day, ready to be searched.
class Been {
  const Been(this.day, this.visit, this.spot, this.words);
  final String day;
  final YfVisit visit;
  final Spot spot;

  /// Everything one may say about it, in small letters.
  final String words;
}

const _months = [
  'january',
  'february',
  'march',
  'april',
  'may',
  'june',
  'july',
  'august',
  'september',
  'october',
  'november',
  'december', //
];
const _eat = {'restaurant', 'cafe', 'fast_food', 'bar', 'tea', 'bakery', 'ice_cream', 'sweets'};

/// The words of a visit: name, kind, area, month in words, year, day of the week, time of the day.
String wordsOfVisit(Spot s, String day, int hour, {String kind = '', String month = ''}) {
  final d = dateOf(day);
  return [
    s.name,
    s.area,
    s.street,
    kind,
    s.kind.replaceAll('_', ' '),
    if (_eat.contains(s.kind)) 'eat food ate',
    _months[d.month - 1],
    month,
    '${d.year}',
    const ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'][d.weekday - 1],
    hour < 11
        ? 'morning'
        : hour < 17
        ? 'afternoon'
        : hour < 21
        ? 'evening'
        : 'night',
  ].join(' ').toLowerCase();
}

const _small = {
  'where',
  'did',
  'i',
  'in',
  'at',
  'the',
  'a',
  'on',
  'was',
  'when',
  'we',
  'last',
  'that',
  'my',
  'have',
  'been',
  'to',
  'of',
};

/// Whether a question such as "Where did I eat in Jaipur in March?" is about this visit.
bool asksFor(String question, String words) => question
    .toLowerCase()
    .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
    .where((x) => x.isNotEmpty && !_small.contains(x))
    .every(words.contains);

final beenProvider = StreamProvider.autoDispose<List<Been>>((ref) async* {
  ref.watch(diaryProvider);
  final files = ref.watch(diaryFilesProvider), l = <Been>[];
  // The newest days first, and shown as they come.
  for (final (i, d) in (await files.days()).indexed) {
    final day = await partsOf(d, await files.read(d));
    for (final v in day.visits.toList().reversed) {
      final s = await spotOfVisit(ref, v);
      final hour = DateTime.fromMillisecondsSinceEpoch(v.from * 1000).hour;
      l.add(Been(d, v, s, wordsOfVisit(s, d, hour, kind: Kinds.of(s.kind).title)));
    }
    if (i % 5 == 4) yield [...l];
  }
  yield l;
});

/// "Find that evening."
class FindDayPage extends ConsumerStatefulWidget {
  const FindDayPage({super.key});
  @override
  ConsumerState<FindDayPage> createState() => _FindDayPageState();
}

class _FindDayPageState extends ConsumerState<FindDayPage> with OnMap {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  List<Been> get _found => [
    for (final b in ref.read(beenProvider).value ?? const <Been>[])
      if (asksFor(_text.text, b.words)) b,
  ];

  @override
  void drawOnMap() {
    final l = _found.take(40).toList();
    showSpots(hands, [for (final b in l) b.spot]);
    if (l.isNotEmpty) hands.fit([for (final b in l) b.spot.at], most: 15);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(beenProvider, (_, _) => redraw());
    final p = context.yf, a = ref.watch(amountsProvider), all = ref.watch(beenProvider), l = _found;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          PageTop(w('Find that evening')),
          YfField(
            controller: _text,
            hint: w('Where did I eat in March?'),
            icon: Ph.magnifyingGlass,
            onPage: true,
            onChanged: (_) {
              setState(() {});
              redraw();
            },
            onSubmitted: (_) => FocusScope.of(context).unfocus(),
          ),
        ],
      ),
      children: [
        if (all.isLoading && l.isEmpty)
          const RowsComing(rows: 5)
        else if (all.hasError)
          CalmCard(AppFailure.of(all.error!).say, icon: Ph.notebook)
        else if (l.isEmpty)
          CalmCard(
            w('No visit fits these words.'),
            icon: Ph.notebook,
            detail: w('Try a place, a kind, a month or a day of the week.'),
          )
        else
          RowsCard([
            for (final b in l.take(80))
              PlaceRow(
                b.spot,
                more: '${a.day(b.visit.from)}, ${a.hour(b.visit.from)}',
                onTap: () => context.push('/diary', extra: b.day),
              ),
          ]),
        if (l.length > 80)
          Text(w('And {n} more.', {'n': l.length - 80}), style: YfType.body.copyWith(color: p.inkSoft)),
      ],
    );
  }
}
