import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/knock.dart';
import '../core/link/live.dart';
import '../core/location.dart';
import '../core/open.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/tell.dart';
import '../core/tones.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/ui/place_row.dart';
import '../search/search.dart';
import 'person.dart';

/// How the walk goes: you walk, it asked you, nobody answered.
enum WalkState { off, walks, asks, alarm }

@immutable
class Walk {
  const Walk({this.now = WalkState.off, this.to, this.secret = '', this.asked = 0, this.by = 0});
  final WalkState now;
  final Spot? to;

  /// The room in which the other one follows.
  final String secret;

  /// When it asked, Unix seconds.
  final int asked;

  /// When you should be there, 0 when that is not known.
  final int by;
  Walk copy({WalkState? now, int? asked}) =>
      Walk(now: now ?? this.now, to: to, secret: secret, asked: asked ?? this.asked, by: by);
}

final walkProvider = NotifierProvider<WalkNow, Walk>(WalkNow.new);

/// Somebody you trust follows your way. When you stand for long or are late it asks whether all is well, and when nobody answers it
/// says so to the one who follows and makes a loud sound.
class WalkNow extends Notifier<Walk> {
  /// Seconds in one place until it asks, and seconds to answer.
  static const still = 240, answer = 60;

  Point? _where;
  int _since = 0;
  Timer? _clock;
  final _loop = Loop();
  static final _id = TellId.of('walk');

  @override
  Walk build() {
    ref.onDispose(() {
      _clock?.cancel();
      _loop.stop();
    });
    ref.listen(meProvider.select((m) => m.here), (_, h) => h == null ? null : moved(h.at));
    LiveNow.arrived.addListener(_there);
    ref.onDispose(() => LiveNow.arrived.removeListener(_there));
    return const Walk();
  }

  void _there() {
    if (LiveNow.arrived.value?.secret == state.secret && state.now != WalkState.off) stop(home: true);
  }

  LiveRoom start(Spot? to, {int seconds = 0}) {
    final r = ref
        .read(liveProvider.notifier)
        .start(
          time: Duration(seconds: seconds > 0 ? seconds * 2 + 3600 : 3 * 3600),
          what: RoomFor.walk,
          arrival: to != null,
          spot: to,
        );
    _where = ref.read(meProvider).at;
    _since = Clock.unix;
    // Half as long again as the way takes, then it asks.
    state = Walk(
      now: WalkState.walks,
      to: to,
      secret: r.secret,
      by: seconds > 0 ? Clock.unix + (seconds * 1.5).round() + 300 : 0,
    );
    _clock?.cancel();
    _clock = Timer.periodic(const Duration(seconds: 5), (_) => look());
    return r;
  }

  void moved(Point at) {
    final before = _where;
    if (before != null && metresBetween(before, at) < 35) return;
    _where = at;
    _since = Clock.unix;
  }

  /// Looks at the clock.
  void look() {
    final now = Clock.unix;
    if (state.now != WalkState.off && ref.read(liveProvider).room(state.secret) == null) return stop();
    switch (state.now) {
      case WalkState.walks when now - _since >= still || state.by > 0 && now > state.by:
        _ask();
      case WalkState.asks when now - state.asked >= answer:
        _alarm();
      default:
        break;
    }
  }

  void _ask() {
    state = state.copy(now: WalkState.asks, asked: Clock.unix);
    ref.read(liveProvider.notifier).feel(state.secret, 'asked');
    Knock.long();
    Tell.now(
      _id,
      w('Is all well?'),
      w('Tap within one minute. Else yfgo tells the one who follows you.'),
      route: '/safe/walk',
      loud: true,
    );
  }

  void _alarm() {
    state = state.copy(now: WalkState.alarm);
    ref.read(liveProvider.notifier).feel(state.secret, 'no answer');
    _loop.play('whistle', whistle());
    Tell.now(_id, w('Nobody answered'), w('Open yfgo to stop the sound or to call.'), route: '/safe/walk', loud: true);
  }

  /// "All is well."
  void fine() {
    if (state.now == WalkState.off) return;
    _loop.stop();
    Tell.cancel(_id);
    _since = Clock.unix;
    // Late once is asked once: from now on only standing still counts.
    state = Walk(now: WalkState.walks, to: state.to, secret: state.secret);
    ref.read(liveProvider.notifier).feel(state.secret, 'ok');
  }

  void stop({bool home = false}) {
    if (state.now == WalkState.off) return;
    final secret = state.secret;
    _clock?.cancel();
    _loop.stop();
    Tell.cancel(_id);
    state = const Walk();
    ref.read(liveProvider.notifier).stop(secret, last: home ? 'there' : '');
    if (home) Tell.now(_id, w('You are there'), w('The one who follows you knows it.'));
  }
}

/// "Walk with me."
class WalkPage extends ConsumerStatefulWidget {
  const WalkPage({super.key});
  @override
  ConsumerState<WalkPage> createState() => _WalkPageState();
}

class _WalkPageState extends ConsumerState<WalkPage> {
  Spot? _to;
  bool _who = false, _busy = false;
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && ref.read(walkProvider).now == WalkState.asks) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() => _busy = true);
    final me = ref.read(meProvider.notifier);
    final no = await me.ask();
    await Tell.ask();
    if (!mounted) return;
    if (no != NoHere.none) {
      setState(() => _busy = false);
      return showYfToast(context, w('yfgo may not know where you are. Allow it in the settings.'));
    }
    final at = ref.read(meProvider).at, to = _to;
    final far = at == null || to == null ? 0 : metresBetween(at, to.at) * 1.35 / 1.2;
    final r = ref.read(walkProvider.notifier).start(to, seconds: far.round());
    final s = ref.read(settingsProvider.notifier), phone = s.get(personPhone);
    final text = [w('Walk with me: you see my way until I am home.'), r.link].join('\n');
    if (phone.isEmpty) {
      await sendOut(context, text: text);
    } else {
      await writeTo(context, phone, text);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, v = ref.watch(walkProvider), a = ref.watch(amountsProvider);
    final now = ref.read(walkProvider.notifier);
    final name = ref.watch(setting(personName)), phone = ref.watch(setting(personPhone));
    if (v.now != WalkState.off) {
      final left = (WalkNow.answer - (Clock.unix - v.asked)).clamp(0, WalkNow.answer);
      return MapPage(
        head: PageTop(w('Walk with me')),
        children: [
          if (v.now == WalkState.walks)
            CalmCard(
              v.to == null ? w('Somebody follows your way.') : w('Until {name}', {'name': v.to!.title}),
              icon: Ph.personSimpleWalk,
              detail: w('When you stand for four minutes, yfgo asks whether all is well.'),
            )
          else ...[
            Text(
              v.now == WalkState.asks ? w('Is all well?') : w('Nobody answered'),
              style: YfType.headline.copyWith(color: v.now == WalkState.alarm ? p.warn : p.ink),
            ),
            Text(
              v.now == WalkState.asks
                  ? w('{n} seconds, then the one who follows you is told.', {'n': left})
                  : w('The one who follows you sees that you did not answer.'),
              style: YfType.body.copyWith(color: p.inkSoft),
            ),
            YfPrimaryButton(label: w('All is well'), icon: Ph.check, onTap: now.fine),
          ],
          YfCard.rows([
            YfRow(
              icon: Ph.usersThree,
              title: w('Who follows'),
              onTap: () => context.push('/live', extra: v.secret),
            ),
            YfRow(icon: Ph.phone, title: w('Numbers for help'), onTap: () => context.push('/sos')),
          ]),
          YfQuietButton(
            label: w('I am there, stop it'),
            icon: Ph.house,
            onPage: true,
            onTap: () => now.stop(home: true),
          ),
        ],
      );
    }
    final home = ref.watch(yourPlacesProvider).where((y) => y.role == 'home').firstOrNull?.spot;
    return MapPage(
      head: PageTop(w('Walk with me')),
      bottom: YfPrimaryButton(
        label: w('Start and send the link'),
        icon: Ph.personSimpleWalk,
        busy: _busy,
        onTap: _busy ? null : _start,
      ),
      children: [
        Text(
          w(
            'Somebody you trust sees your way in a browser. If you stop for long, yfgo asks you. If you do not answer, it tells them and makes a loud sound.',
          ),
          style: YfType.body.copyWith(color: p.inkSoft),
        ),
        YfCard.rows([
          YfRow(
            icon: Ph.flag,
            title: _to?.title ?? w('Where to?'),
            detail: _to == null
                ? w('Without a place it runs for three hours')
                : [
                    if (ref.read(meProvider).at case final Point at) a.way(metresBetween(at, _to!.at)),
                    w('it ends when you are there'),
                  ].join(', '),
            onTap: () async {
              final s = await Search.pick(context, title: w('Where do you go?'));
              if (s != null && mounted) setState(() => _to = s);
            },
          ),
          if (home != null && _to == null)
            YfRow(
              icon: Ph.house,
              title: w('Home'),
              trailing: const SizedBox.shrink(),
              onTap: () => setState(() => _to = home),
            ),
          YfRow(
            icon: Ph.user,
            title: phone.isEmpty ? w('Choose the person you trust') : (name.isEmpty ? phone : name),
            detail: phone.isEmpty ? w('Or send the link to anybody when you start') : null,
            onTap: () => setState(() => _who = !_who),
          ),
        ]),
        if (_who) const PersonCard(),
        Text(
          w(
            'It needs the internet and your location on, also with the screen off. It does not call anybody by itself.',
          ),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
