import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/entries.dart';
import '../core/link/live.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/ui/code_view.dart';
import '../core/words/words.dart';
import '../directions/directions.dart';
import '../map/finger.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/looks/inks.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../place/place.dart';
import 'share_page.dart';

/// The colour of a person in a room, the same on every device.
String colourOfPerson(String author) => Inks.people[author.codeUnits.fold(0, (a, c) => a + c) % Inks.people.length];

/// Who is where in one room.
class LivePage extends ConsumerStatefulWidget {
  const LivePage({super.key, required this.secret});
  final String secret;
  @override
  ConsumerState<LivePage> createState() => _LivePageState();
}

class _LivePageState extends ConsumerState<LivePage> with OnMap {
  bool _code = false, _draws = false, _fitted = false;
  String _follow = '';
  Timer? _clock;
  late List<List<Point>> _lines = [...ref.read(liveProvider.notifier).drawn(_secret)];

  @override
  void initState() {
    super.initState();
    if (secretOf(widget.secret) != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => mounted ? ref.read(liveProvider.notifier).join(widget.secret) : null,
      );
    }
    _clock = Timer.periodic(const Duration(seconds: 20), (_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  /// The page is opened with a secret, or with a whole link from outside.
  late final String _secret = secretOf(widget.secret) ?? widget.secret;
  LiveRoom? get _room => ref.read(liveProvider).room(_secret);

  @override
  List<String> get overlays => const ['pins', 'dots', 'lines'];

  @override
  void drawOnMap() {
    final r = _room, people = ref.read(liveProvider).of(_secret);
    if (r == null) return;
    hands
      ..mark([if (r.spot != null) Pin(r.spot!.at, icon: 'flag', text: r.spot!.title, spot: r.spot)])
      ..put(
        'dots',
        collection([
          for (final x in people)
            if (x.at != null)
              pointAt(x.at!, {
                'c': colourOfPerson(x.author),
                'r': 11,
                't': x.says,
                'id': 'p${x.author.substring(0, 8)}',
              }),
        ]),
      )
      ..put(
        'lines',
        collection([
          for (final x in people)
            for (final l in x.lines)
              if (l.length > 1) lineOf(l, {'c': colourOfPerson(x.author), 'w': 5, 'o': 0.9}),
          for (final l in _lines)
            if (l.length > 1) lineOf(l, const {'w': 5, 'o': 0.9}),
        ]),
      );
    final f = people.where((x) => x.author == _follow).firstOrNull;
    if (f?.at != null) {
      hands.glide(f!.at!);
      return;
    }
    if (_fitted) return;
    final all = [for (final x in people) ?x.at, ?r.spot?.at];
    final me = ref.read(meProvider).at;
    if (all.isEmpty) {
      if (me != null && (hands.cam.value?.zoom ?? 0) < 12) hands.fly(me, zoom: 15);
      return;
    }
    _fitted = true;
    hands.fit([...all, if (me != null && all.every((p) => metresBetween(p, me) < 80000)) me], most: 16);
  }

  void _put(List<List<Point>> l) {
    setState(() => _lines = l);
    ref.read(liveProvider.notifier).draw(_secret, l);
    redraw();
  }

  @override
  Widget build(BuildContext context) {
    final live = ref.watch(liveProvider), r = live.room(_secret), p = context.yf, a = ref.watch(amountsProvider);
    ref.listen(liveProvider, (_, _) => redraw());
    if (r == null) {
      return MapPage(
        head: PageTop(w('Together')),
        children: [
          CalmCard(
            w('This has ended.'),
            icon: Ph.checkCircle,
            action: w('Share again'),
            onAction: () => context.pushReplacement('/share'),
          ),
        ],
      );
    }
    final people = live.of(r.secret), me = ref.watch(meProvider.select((m) => m.at)), now = Clock.unix;
    final late = r.what == RoomFor.meet && r.at > 0;
    String about(Someone x) {
      final spot = r.spot;
      return [
        if (x.state == 'there') w('is there'),
        if (x.state == 'asked') w('was asked whether all is well'),
        if (x.to.isNotEmpty && x.arrive > 0)
          w('to {name}, there at {t}', {'name': x.to, 't': a.hour(x.arrive)})
        else if (late && spot != null && x.at != null)
          metresBetween(x.at!, spot.at) < 120
              ? w('is there')
              : w('{way} to go', {'way': a.way(metresBetween(x.at!, spot.at))}),
        if (late && x.arrive > r.at + 180) w('{t} late', {'t': a.time((x.arrive - r.at).toDouble())}),
        if (x.at == null)
          w('sees you, and does not share a place')
        else ...[
          if (me != null) w('{way} from you', {'way': a.way(metresBetween(me, x.at!))}),
          if (x.speed > 2) '${a.speed(x.speed)} ${a.speedWord}',
          now - x.when < 45 ? w('now') : w('{t} ago', {'t': a.time((now - x.when).toDouble())}),
        ],
      ].join(', ');
    }

    final alarm = people.where((x) => x.state == 'no answer').firstOrNull;
    return MapPage(
      onMap: _draws
          ? FingerLine(
              map: hands,
              onLine: (l) => _put([..._lines, l]),
              onMove: (l) => hands.put(
                'lines',
                collection([
                  for (final x in [..._lines, l]) lineOf(x, const {'w': 5, 'o': 0.9}),
                ]),
              ),
            )
          : null,
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(
            roomTitle(r),
            actions: [
              if (r.spot != null)
                YfIconButton(icon: Ph.mapPin, label: w('The place'), onTap: () => Place.open(context, r.spot!)),
              YfIconButton(icon: Ph.shareNetwork, label: w('Send the link'), onTap: () => invite(context, ref, r)),
            ],
          ),
          Text(
            [
              if (r.what == RoomFor.meet && r.at > 0) '${a.day(r.at)} ${a.hour(r.at)}, ${inTime(r.at, a)}',
              if (!live.there) w('Looking for a relay …') else w('ends at {t}', {'t': a.hour(r.until)}),
            ].join(', '),
            style: YfType.strong.copyWith(color: p.inkSoft),
          ),
        ],
      ),
      children: [
        if (alarm != null)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Text(
                  w('{name} did not answer. Call now.', {'name': alarm.says}),
                  style: YfType.heading.copyWith(color: p.warn),
                ),
                if (hasPage(ref, '/sos'))
                  YfQuietButton(label: w('Numbers for help'), icon: Ph.phone, onTap: () => context.push('/sos')),
              ],
            ),
          ),
        if (people.isEmpty)
          CalmCard(
            r.mine ? w('Send the link to somebody.') : w('Nobody shares here now.'),
            icon: Ph.usersThree,
            detail: r.mine ? w('Whoever has it sees you, in yfgo or in a browser.') : null,
            action: r.mine ? w('Send the link') : null,
            onAction: () => invite(context, ref, r),
          )
        else
          YfCard.rows([
            for (final x in people)
              YfRow(
                icon: _follow == x.author ? Ph.navigationArrow : Ph.user,
                title: x.says,
                detail: about(x),
                trailing: x.at == null
                    ? const SizedBox.shrink()
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          YfIconButton(
                            icon: Ph.compass,
                            label: w('An arrow to {name}', {'name': x.says}),
                            onTap: () => context.push('/live/find', extra: (r.secret, x.author)),
                          ),
                          YfIconButton(
                            icon: Ph.arrowBendUpRight,
                            label: w('Directions'),
                            onTap: () => Directions.open(context, Spot(at: x.at!, name: x.says, source: 'you')),
                          ),
                        ],
                      ),
                onTap: () {
                  setState(() => _follow = _follow == x.author ? '' : x.author);
                  if (x.at != null) hands.fly(x.at!, zoom: 15.5);
                },
              ),
          ]),
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.broadcast,
            title: w('They see where I am'),
            value: r.shows,
            onChanged: (x) async {
              final live = ref.read(liveProvider.notifier);
              if (x && await ref.read(meProvider.notifier).ask() != NoHere.none) return;
              live.change(r.copy(shows: x));
            },
          ),
          YfSwitchRow(
            icon: Ph.pencilSimple,
            title: w('Draw on the map'),
            detail: _draws ? w('Your finger draws. Switch it off to move the map.') : null,
            value: _draws,
            onChanged: (x) => setState(() => _draws = x),
          ),
          if (_lines.isNotEmpty)
            YfRow(
              icon: Ph.arrowCounterClockwise,
              title: w('Take the last line away'),
              trailing: const SizedBox.shrink(),
              onTap: () => _put(_lines.sublist(0, _lines.length - 1)),
            ),
          YfRow(
            icon: Ph.qrCode,
            title: w('Show the code'),
            detail: w('For somebody beside you'),
            onTap: () => setState(() => _code = !_code),
          ),
          YfRow(
            icon: Ph.copySimple,
            title: w('Copy the link'),
            trailing: const SizedBox.shrink(),
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: r.link));
              if (context.mounted) showYfToast(context, w('Copied.'));
            },
          ),
          if (r.mine && !r.arrival)
            YfRow(
              icon: Ph.clock,
              title: w('One hour longer'),
              trailing: const SizedBox.shrink(),
              onTap: () => ref.read(liveProvider.notifier).change(r.copy(until: r.until + 3600)),
            ),
        ]),
        if (_code) Center(child: CodeView(r.link, size: 240)),
        YfQuietButton(
          label: r.mine ? w('Stop sharing') : w('Leave'),
          icon: Ph.stopCircle,
          onPage: true,
          onTap: () => ref.read(liveProvider.notifier).stop(r.secret),
        ),
      ],
    );
  }
}
