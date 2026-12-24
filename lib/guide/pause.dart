import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/chrome.dart';
import '../world/regions.dart';
import '../world/ways.dart';
import 'guide_service.dart';

/// Minutes at the wheel before a stop is proposed. 0 for never.
const pauseSetting = Setting('guide.pause', 120);

/// A place for a break: its spot, the metres along the way where one leaves it, and the seconds that it adds.
class PauseSpot {
  const PauseSpot(this.spot, this.metres, this.adds);
  final Spot spot;
  final double metres, adds;
}

/// How long somebody is at the wheel without a rest. A stand of ten minutes counts as one.
class Wheel {
  int _since = 0, _still = 0;

  /// Minutes, after a position at a moment with a speed in km/h.
  int at(int when, double speed) {
    if (_since == 0) _since = when;
    if (speed > 5) {
      if (_still > 0 && when - _still >= 600) _since = when;
      _still = 0;
    } else {
      if (_still == 0) _still = when;
      if (when - _still >= 600) return 0;
    }
    return (when - _since) ~/ 60;
  }
}

/// Nice before useful: a view, then a park or water, then a cafe.
const _nice = {
  'viewpoint': 3.0,
  'waterfall': 3.0,
  'beach': 2.6,
  'lake': 2.4,
  'park': 2.0,
  'garden': 2.0,
  'cafe': 1.6,
  'tea': 1.5,
};

/// The nicest stop within three minutes of the way, in the next 25 minutes.
Future<PauseSpot?> findPause(YfIndex index, Way way, double gone, double speed) async {
  final mps = (speed / 3.6).clamp(8, 36).toDouble(), out = <(double, PauseSpot)>[];
  for (var ahead = mps * 180; ahead < mps * 1500; ahead += 2500) {
    final m = gone + ahead;
    if (m > way.metres - 3000) break;
    final (p, _) = way.at(m);
    for (final n in await index.near(
      lon: p.$1,
      lat: p.$2,
      only: YfFilter(flags: const [], open: false, kinds: _nice.keys.toList()),
      within: 1600,
      most: 12,
      when: Clock.unix + (ahead / mps).round(),
    )) {
      if (n.place.name.isEmpty) continue;
      final (along, off) = way.nearest((n.place.lon, n.place.lat));
      // There and back again on small streets, at about 25 km/h.
      final adds = off * 1.4 * 2 / 7;
      if (adds > 360 || along < gone + mps * 120) continue;
      final score = _nice[n.place.kind]! + n.place.known * 2 - adds / 200;
      out.add((score, PauseSpot(Spot.of(n.place), along, adds)));
    }
    if (out.length > 40) break;
  }
  if (out.isEmpty) return null;
  return (out..sort((a, b) => b.$1.compareTo(a.$1))).first.$2;
}

/// "Two hours at the wheel. Lodhi Garden is in 12 min." Once, and again only after the same time.
class PauseCard extends ConsumerStatefulWidget {
  const PauseCard({super.key, required this.view});
  final GuideView view;
  @override
  ConsumerState<PauseCard> createState() => _PauseCardState();
}

class _PauseCardState extends ConsumerState<PauseCard> {
  final _wheel = Wheel();
  PauseSpot? _spot;
  int _not = 0;
  bool _busy = false;

  @override
  void didUpdateWidget(PauseCard old) {
    super.didUpdateWidget(old);
    final v = widget.view, n = v.now, after = ref.read(settingsProvider.notifier).get(pauseSetting);
    if (n == null || !v.way.about.by.motor) return;
    final minutes = _wheel.at(Clock.unix, n.speed);
    if (after == 0 || minutes < after || _spot != null || _busy || Clock.unix < _not) return;
    _look(v);
  }

  Future<void> _look(GuideView v) async {
    _busy = true;
    _not = Clock.unix + 600; // when nothing is found it looks again later
    final index = ref.read(engineProvider).value?.index;
    final s = index == null ? null : await findPause(index, v.way, v.now!.gone, v.now!.speed);
    _busy = false;
    if (mounted && s != null) setState(() => _spot = s);
  }

  void _later() => setState(() {
    _spot = null;
    _not = Clock.unix + 1800;
  });

  @override
  Widget build(BuildContext context) {
    final s = _spot, n = widget.view.now, p = context.yf, m = ref.watch(amountsProvider);
    if (s == null || n == null) return const SizedBox.shrink();
    final left = s.metres - n.gone;
    if (left < 300) return const SizedBox.shrink();
    final time = m.time(left / (n.speed / 3.6).clamp(8, 36));
    return FloatingCard(
      radius: YfRadii.card,
      child: YfCard(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Text(w('Time for a break?'), style: YfType.strong.copyWith(color: p.ink)),
            Text(
              w('{place} is in {time}, and takes {adds} more.', {
                'place': s.spot.title,
                'time': time,
                'adds': m.time(s.adds),
              }),
              style: YfType.body.copyWith(color: p.inkSoft),
            ),
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: YfQuietButton(
                    label: w('Stop there'),
                    icon: Ph.coffee,
                    onTap: () {
                      ref.read(guideProvider.notifier).goBy(s.spot);
                      _later();
                    },
                  ),
                ),
                Expanded(
                  child: YfQuietButton(label: w('Not now'), onTap: _later),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
