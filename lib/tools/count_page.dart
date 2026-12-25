import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/area.dart';
import '../core/bridge/api/search.dart';
import '../core/errors.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../search/search.dart';
import '../world/area_online.dart';
import 'from_here.dart';

const _sorts = [
  ('Food', Ph.forkKnife, ['restaurant', 'fast_food', 'cafe', 'bakery']),
  ('Shops', Ph.shoppingBag, ['supermarket', 'convenience', 'clothes', 'electronics', 'market', 'shop']),
  ('Pharmacies', Ph.pill, ['pharmacy']),
  ('Doctors', Ph.firstAid, ['doctor', 'clinic', 'hospital']),
  ('Schools', Ph.graduationCap, ['school', 'kindergarten', 'university']),
  ('Parks', Ph.tree, ['park', 'garden', 'playground']),
  ('Cash', Ph.money, ['atm', 'bank']),
  ('Stops', Ph.train, ['metro', 'train', 'bus_station', 'bus_stop', 'tram']),
  ('Places to pray', Ph.handsPraying, ['temple', 'mosque', 'church', 'gurdwara', 'worship']),
  ('Hotels', Ph.bed, ['hotel', 'hostel', 'guest_house']),
];

/// Counts what is around one place and another: how many cafes here and there?
class CountPage extends ConsumerStatefulWidget {
  const CountPage({super.key, this.spot});
  final Spot? spot;
  @override
  ConsumerState<CountPage> createState() => _CountPageState();
}

class _CountPageState extends ConsumerState<CountPage> {
  late Spot _a = startOf(ref, widget.spot);
  Spot? _b;
  int _km = 2;
  final Map<String, List<int>> _counts = {};
  final Map<String, AppFailure> _failed = {};
  final _runs = [Latest(), Latest()];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask(_a, 0));
  }

  @override
  void dispose() {
    for (final r in _runs) {
      r.stop();
    }
    super.dispose();
  }

  String _key(Spot s) => '${s.at.$1},${s.at.$2},$_km';

  Future<void> _ask(Spot s, int side) async {
    final key = _key(s);
    if (_counts.containsKey(key)) return;
    try {
      final index = await ref.read(areaOnlineProvider).index(s.at);
      if (index == null) throw AppFailure('no-places', w('The places there cannot be loaded now.'));
      final shape = YfShape.circle(lon: s.at.$1, lat: s.at.$2, metres: _km * 1000).toJson();
      final l = await _runs[side](
        (stop) async => [
          for (final (_, _, kinds) in _sorts)
            await index.countInside(
              only: YfFilter(flags: const [], open: false, kinds: kinds, shape: shape),
              stop: stop,
            ),
        ],
      );
      if (mounted) setState(() => _counts[key] = l);
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (!e.stopped && mounted) setState(() => _failed[key] = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), b = _b;
    final left = _counts[_key(_a)], right = b == null ? null : _counts[_key(b)];
    final failure = _failed[_key(_a)] ?? (b == null ? null : _failed[_key(b)]);
    Widget number(int? n, bool more) => SizedBox(
      width: 66,
      child: Text(
        n == null ? '…' : a.number(n),
        textAlign: TextAlign.end,
        style: YfType.numberSmall.copyWith(color: more ? p.ink : p.inkSoft, fontSize: 17),
      ),
    );
    return MapPage(
      head: PageTop(w('Count and compare')),
      children: [
        FromRow(
          spot: _a,
          title: w('The first place'),
          onChanged: (s) {
            setState(() => _a = s);
            _ask(s, 0);
          },
        ),
        if (b == null)
          YfQuietButton(
            label: w('Compare with another place'),
            icon: Ph.plus,
            onPage: true,
            onTap: () async {
              final s = await Search.pick(context, title: w('Compare with which place?'));
              if (s == null || !mounted) return;
              setState(() => _b = s);
              _ask(s, 1);
            },
          )
        else
          FromRow(
            spot: b,
            title: w('The second place'),
            onChanged: (s) {
              setState(() => _b = s);
              _ask(s, 1);
            },
          ),
        YfChips<int>(
          value: _km,
          choices: [
            for (final k in const [1, 2, 5]) YfChoice(k, w('Within {way}', {'way': a.within(k * 1000)})),
          ],
          onChanged: (x) {
            setState(() => _km = x);
            _ask(_a, 0);
            if (_b case final s?) _ask(s, 1);
          },
        ),
        if (failure != null)
          Text(failure.say, style: YfType.body.copyWith(color: p.inkSoft))
        else
          YfCard(
            child: Column(
              spacing: 14,
              children: [
                for (final (i, (title, icon, _)) in _sorts.indexed)
                  Row(
                    spacing: 12,
                    children: [
                      Icon(icon, size: 20, color: p.inkSoft),
                      Expanded(
                        child: Text(w(title), style: YfType.strong.copyWith(color: p.ink)),
                      ),
                      number(left?[i], right == null || (left?[i] ?? 0) >= right[i]),
                      if (b != null) number(right?[i], (right?[i] ?? 0) >= (left?[i] ?? 0)),
                    ],
                  ),
              ],
            ),
          ),
        Text(
          w('Counted in the open map. Where few people have mapped, fewer are known than there are.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
