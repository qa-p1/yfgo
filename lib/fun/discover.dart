import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/entries.dart';
import '../core/location.dart';
import '../core/settings.dart';
import '../core/tried.dart';
import '../core/words/words.dart';
import '../core/yours.dart';

const _shown = Setting<List<String>>('fun.new.shown', []), _when = Setting('fun.new.when', 0);

/// The moment in which a feature helps.
class Moment {
  const Moment(this.route, this.icon, this.title, this.detail, this.fits);
  final String route;
  final IconData icon;

  /// English, shown through `w()`.
  final String title, detail;
  final bool Function(Now n) fits;
}

/// What is known of this moment without asking anybody.
class Now {
  const Now({
    required this.hour,
    required this.day,
    required this.speed,
    required this.saved,
    required this.home,
    required this.high,
  });
  final int hour, day;
  final double speed, high;
  final int saved;
  final bool home;
}

final _moments = <Moment>[
  Moment(
    '/anywhere',
    Ph.shuffle,
    'Take me anywhere',
    'One good place within your time, that you have not seen.',
    (n) => n.day >= 6 && n.hour > 8 && n.hour < 18,
  ),
  Moment(
    '/tonight',
    Ph.star,
    'The sky tonight',
    'Which star is that? Hold the phone up.',
    (n) => n.hour >= 19 || n.hour < 2,
  ),
  Moment(
    '/sunset',
    Ph.sunHorizon,
    'Sunset',
    'Where the sun goes down best today, and when.',
    (n) => n.hour >= 15 && n.hour < 18,
  ),
  Moment(
    '/walk/round',
    Ph.arrowsClockwise,
    'Round trip',
    '40 minutes on foot, and back at your door.',
    (n) => n.hour >= 6 && n.hour < 10 || n.hour >= 17 && n.hour < 20,
  ),
  Moment(
    '/share',
    Ph.shareNetwork,
    'Share where you are',
    'A link for one hour. It works in every browser.',
    (n) => n.speed > 4,
  ),
  Moment(
    '/safe/walk',
    Ph.personSimpleWalk,
    'Walk with me',
    'Somebody sees that you came home.',
    (n) => n.hour >= 21 || n.hour < 4,
  ),
  Moment('/peaks', Ph.mountains, 'Every peak you see', 'The skyline around you with every name.', (n) => n.high > 700),
  Moment('/devices', Ph.laptop, 'Your devices', 'The same places on all of them, with no account.', (n) => n.saved > 8),
  Moment('/saved/homes', Ph.house, 'Home and work', 'Set them once, then they are one tap away.', (n) => !n.home),
  Moment('/guess', Ph.buildings, 'Guess the city', 'Only its streets. A new one every day.', (n) => n.hour >= 12),
  Moment('/make/run', Ph.heart, 'Draw with your run', 'A heart on real streets.', (n) => n.day >= 5),
  Moment('/offline', Ph.downloadSimple, 'Offline maps', 'Save your city now, for the day without signal.', (n) => true),
  Moment('/fix', Ph.pencilSimple, 'Fix the map', 'A shop is missing? Three taps, and every map has it.', (n) => true),
  Moment('/make/poster', Ph.image, 'Poster', 'Your street as a picture for the wall.', (n) => true),
  Moment('/diary', Ph.notebook, 'Your diary', 'Where was I in March? Only this device knows.', (n) => n.saved > 3),
];

/// The one that helps now. Null for most of the time: one card in three days, and none twice.
final momentProvider = Provider.autoDispose<Moment?>((ref) {
  if (!ref.watch(setting(discoverOn))) return null;
  final last = ref.watch(setting(_when)), shown = ref.watch(setting(_shown));
  // The first days belong to the map itself.
  if (last == 0 || Clock.unix - last < 3 * 86400) return null;
  final here = ref.watch(
    meProvider.select((m) => m.here == null ? null : (m.here!.speed > 4, (m.here!.height ?? 0) > 700)),
  );
  final t = Clock.now(), opened = ref.read(setting(openedPages)), parts = ref.read(partsProvider);
  final n = Now(
    hour: t.hour,
    day: t.weekday,
    speed: here?.$1 ?? false ? 10 : 0,
    high: here?.$2 ?? false ? 1000 : 0,
    saved: ref.read(yourPlacesProvider).length,
    home: ref.read(roleProvider('home')) != null,
  );
  return _moments
      .where((m) => !shown.contains(m.route) && !opened.contains(m.route) && hasPageOf(parts, m.route) && m.fits(n))
      .firstOrNull;
});

/// Small and quiet on the start page.
class SomethingNew extends ConsumerWidget {
  const SomethingNew({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(momentProvider);
    if (m == null) return const SizedBox.shrink();
    void done() {
      final s = ref.read(settingsProvider.notifier);
      s
        ..put(_shown, [...s.get(_shown), m.route])
        ..put(_when, Clock.unix);
    }

    return YfCard.rows([
      YfRow(
        icon: m.icon,
        title: w(m.title),
        detail: w(m.detail),
        onTap: () {
          done();
          context.push(m.route);
        },
        trailing: YfIconButton(icon: Ph.x, label: w('Close'), onTap: done),
      ),
    ]);
  }
}

/// Counts the three days from the first start on.
void startDiscover(WidgetRef ref) {
  final s = ref.read(settingsProvider.notifier);
  if (s.get(_when) == 0) s.put(_when, Clock.unix);
}
