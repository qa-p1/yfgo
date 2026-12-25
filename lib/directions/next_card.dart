import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Table;
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/stop.dart';
import '../core/clock.dart';
import '../core/db/db.dart' show Table, dbProvider, rowsProvider;
import '../core/learn.dart';
import '../core/leave.dart';
import '../core/location.dart';
import '../core/next.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/ui/chip.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/kinds.dart';
import '../search/search.dart';
import '../world/ways.dart';
import 'directions.dart';
import 'trip.dart' show travelSetting;

/// Places that are never guessed, by [keyOf].
const _never = Setting<List<String>>('next.never', []);

/// The card is away until this moment.
const _hidden = Setting('next.hidden', 0);

/// Every five minutes the guess is made again: an hour changes what is likely.
final _fiveMinutes = NotifierProvider.autoDispose<_Beat, int>(_Beat.new);

class _Beat extends Notifier<int> {
  @override
  int build() {
    final t = Timer.periodic(const Duration(minutes: 5), (_) => state = Clock.unix);
    ref.onDispose(t.cancel);
    return Clock.unix;
  }
}

/// Where the person is, to about 300 m: a step does not ask again.
final _about = Provider.autoDispose<Point?>((ref) {
  final p = ref.watch(
    meProvider.select((m) {
      final at = m.here == null || m.here!.rough ? null : m.at;
      return at == null ? null : ((at.$1 * 300).round() / 300, (at.$2 * 300).round() / 300);
    }),
  );
  return p;
});

final nextProvider = Provider.autoDispose<Next?>((ref) {
  ref.watch(_fiveMinutes);
  final at = ref.watch(_about);
  final learns = ref.watch(setting(learnSetting));
  return guessNext(
    learns ? [for (final r in ref.watch(rowsProvider(Table.learnt)).value ?? const []) ?Went.of(r)] : const [],
    now: Clock.now(),
    at: at,
    home: ref.watch(roleProvider('home'))?.spot,
    work: ref.watch(roleProvider('work'))?.spot,
    never: ref.watch(setting(_never)).toSet(),
    usual: [for (final y in ref.watch(yourPlacesProvider)) ?Usual.of(y.spot, y.row.body)],
  );
});

/// The way there now, by what the person mostly takes. Null while it is looked for, or when nobody knows one.
final nextWayProvider = FutureProvider.autoDispose.family<Way?, (Point, Point, YfBy)>((ref, k) async {
  ref.watch(_fiveMinutes);
  final stop = YfStop();
  ref.onDispose(stop.stop);
  try {
    return (await ref.read(wayFinderProvider).find(WayAsk(stops: [k.$1, k.$2], by: k.$3, most: 1), stop)).firstOrNull;
  } on Object {
    return null;
  }
});

YfBy _by(WidgetRef ref, Next n) {
  final known = YfBy.values.asNameMap()[n.by];
  if (known != null && known != YfBy.transit) return known;
  return switch (Travel.values.asNameMap()[ref.watch(setting(travelSetting))]) {
    Travel.walk => YfBy.walk,
    Travel.bike => YfBy.bike,
    Travel.moto => YfBy.motorbike,
    _ => YfBy.car,
  };
}

Way? _way(WidgetRef ref, Next n) {
  final at = ref.watch(_about);
  return at == null ? null : ref.watch(nextWayProvider((at, n.to.at, _by(ref, n)))).value;
}

(IconData, String) _name(Next n, String own) => switch (n.role) {
  'home' => (Ph.house, w('Home')),
  'work' => (Ph.briefcase, w('Work')),
  _ => (Kinds.of(n.to.kind).icon, own.isEmpty ? n.to.title : own),
};

/// The first chip, or null: somebody who is at home and has no habit now needs none.
Widget? nextChipOf(Ref ref) =>
    ref.watch(nextProvider) == null && ref.watch(roleProvider('home')) != null ? null : const NextChip();

/// The first chip of the start page: "Home, 24 min".
class NextChip extends ConsumerWidget {
  const NextChip({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(nextProvider), m = ref.watch(amountsProvider);
    // Until home is known the chip asks for it.
    if (n == null) return MapChip(icon: Ph.house, label: w('Home'), onTap: () => context.push('/go?to=home'));
    final way = _way(ref, n);
    final (icon, name) = _name(n, ref.watch(yourPlaceProvider(n.to))?.own ?? '');
    return MapChip(
      icon: icon,
      label: way == null ? name : '$name, ${m.time(way.seconds)}',
      onTap: () => Directions.open(context, n.to, by: way?.about.by),
    );
  }
}

/// "Home in 24 min", before anybody asks. Only for a habit, one at most, and gone with one tap.
class NextCard extends ConsumerWidget {
  const NextCard({super.key});

  void _hide(BuildContext context, WidgetRef ref, Next n) {
    final s = ref.read(settingsProvider.notifier)..put(_hidden, Clock.unix + 12 * 3600);
    final learn = ref.read(learnProvider);
    showYfToast(
      context,
      w('Gone for today.'),
      action: w('Never this place'),
      onAction: () {
        s.put(_never, {...s.get(_never), keyOf(n.to)}.toList());
        learn.forgetPlace(n.to);
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(nextProvider), m = ref.watch(amountsProvider);
    if (n == null || !n.card || ref.watch(setting(_hidden)) > Clock.unix) return const SizedBox.shrink();
    final way = _way(ref, n);
    if (way == null) return const SizedBox.shrink();
    final (icon, name) = _name(n, ref.watch(yourPlaceProvider(n.to))?.own ?? '');
    return YfCard(
      child: YfRow(
        icon: icon,
        title: w('{place} in {time}', {'place': name, 'time': m.time(way.seconds)}),
        detail: [
          w('There at {time}', {'time': m.hour(Clock.unix + way.seconds.round())}),
          w('as {n} times before at this hour', {'n': n.times}),
        ].join(', '),
        trailing: YfIconButton(icon: Ph.x, label: w('Not now'), onTap: () => _hide(context, ref, n)),
        onTap: () => Directions.open(context, n.to, by: way.about.by),
      ),
    );
  }
}

/// "Take me home", from a shortcut, a long press on the icon, or the chip. The first time it asks where home is.
class GoPage extends ConsumerStatefulWidget {
  const GoPage({super.key, required this.role, this.start = false});

  /// `home` or `work`.
  final String role;

  /// Sets off at once.
  final bool start;
  @override
  ConsumerState<GoPage> createState() => _GoPageState();
}

class _GoPageState extends ConsumerState<GoPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _go());
  }

  Future<void> _go() async {
    final rows = await ref.read(dbProvider).all(Table.places);
    if (!mounted) return;
    Spot? to;
    for (final r in rows) {
      if (r['role'] == widget.role && r['spot'] is Map) to = Spot.fromJson((r['spot']! as Map).cast());
    }
    if (to == null) {
      final home = widget.role == 'home';
      to = await Search.pick(context, title: home ? w('Where is home?') : w('Where do you work?'));
      if (!mounted) return;
      if (to == null) {
        leave(context);
        return;
      }
      await ref.read(yourPlaces).role(to, widget.role);
      if (!mounted) return;
    }
    context.pushReplacement(
      '/directions',
      extra: DirectionsAsk(to: to, go: widget.start),
    );
  }

  @override
  Widget build(BuildContext context) =>
      MapPage(head: PageTop(widget.role == 'home' ? w('Home') : w('Work')), children: const []);
}
