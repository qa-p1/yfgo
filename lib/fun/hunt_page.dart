import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/knock.dart';
import '../core/location.dart';
import '../core/open.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../map/ui/qr.dart';
import 'hunt.dart';

/// Hides clues for children or friends, and gives the hunt to them as a code.
class HuntPage extends ConsumerStatefulWidget {
  const HuntPage({super.key});
  @override
  ConsumerState<HuntPage> createState() => _HuntPageState();
}

class _HuntPageState extends ConsumerState<HuntPage> with OnMap {
  final _prize = TextEditingController(), _riddle = TextEditingController(), _code = TextEditingController();
  bool _shows = false;

  @override
  void initState() {
    super.initState();
    _prize.text = ref.read(madeHunt).prize;
  }

  @override
  void dispose() {
    _prize.dispose();
    _riddle.dispose();
    _code.dispose();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['pins'];
  @override
  void drawOnMap() => hands.mark([for (final (i, c) in ref.read(madeHunt).clues.indexed) Pin(c.at, icon: '${i + 1}')]);

  @override
  bool onMapTap(MapTap tap) {
    final t = _riddle.text.trim(), h = ref.read(madeHunt);
    if (t.isEmpty) {
      showYfToast(context, w('Write the riddle first, then tap where it leads.'));
      return true;
    }
    if (h.clues.length >= 40) return true;
    keepMade(ref, h.copy(clues: [...h.clues, Clue(tap.at, t)]));
    _riddle.clear();
    FocusScope.of(context).unfocus();
    return true;
  }

  void _take(String text) {
    final h = Hunt.read(text);
    if (h == null) return showYfToast(context, w('This is no treasure hunt.'));
    keepPlayed(ref, h);
    context.push('/hunt/play');
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(madeHunt, (_, _) => redraw());
    final p = context.yf, h = ref.watch(madeHunt), plays = ref.watch(playedHunt);
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Treasure hunt')),
          Text(
            _riddle.text.trim().isEmpty
                ? w('Write a riddle, then tap the map where it leads.')
                : w('Now tap where it leads.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
        ],
      ),
      children: [
        if (plays.clues.isNotEmpty && !plays.done)
          RowsCard([
            PlainRow(
              lead: const YfBadge(Ph.compass),
              title: PlainRow.titleText(context, w('Go on hunting')),
              under: PlainRow.underText(
                context,
                w('{n} of {all} found', {'n': plays.found, 'all': plays.clues.length}),
              ),
              onTap: () => context.push('/hunt/play'),
            ),
          ]),
        YfField(
          controller: _riddle,
          hint: w('Where water sleeps under the oldest tree …'),
          icon: Ph.question,
          lines: 2,
          onChanged: (_) => setState(() {}),
        ),
        if (h.clues.isNotEmpty) ...[
          YfCard.rows([
            for (final (i, c) in h.clues.indexed)
              YfRow(
                icon: Ph.mapPin,
                title: '${i + 1}. ${c.riddle}',
                onTap: () => hands.fly(c.at, zoom: 17.5),
                trailing: YfIconButton(
                  icon: Ph.x,
                  label: w('Take it away'),
                  onTap: () => keepMade(ref, h.copy(clues: [...h.clues]..removeAt(i))),
                ),
              ),
          ]),
          YfField(
            controller: _prize,
            hint: w('What waits at the end? Shown when all are found'),
            icon: Ph.gift,
            onChanged: (t) => keepMade(ref, ref.read(madeHunt).copy(prize: t.trim())),
          ),
          YfPrimaryButton(
            label: _shows ? w('Hide the code') : w('Give it to the hunters'),
            icon: Ph.qrCode,
            onTap: () => setState(() => _shows = !_shows),
          ),
          if (_shows) ...[
            // A long hunt makes a code that no camera reads.
            if (h.link.length < 1200) Center(child: QrCard(h.link, size: 260)),
            YfQuietButton(
              label: w('Send the link'),
              icon: Ph.shareNetwork,
              onPage: true,
              onTap: () => sendOut(context, text: h.link),
            ),
            Text(
              w('They open it in yfgo. Nothing goes over the internet but the message that you send.'),
              style: YfType.caption.copyWith(color: p.inkSoft),
            ),
          ],
          YfQuietButton(
            label: w('Try it yourself'),
            icon: Ph.play,
            onPage: true,
            onTap: () {
              keepPlayed(ref, h.copy(found: 0));
              context.push('/hunt/play');
            },
          ),
        ],
        YfSection(w('You got one?')),
        if (hasPage(ref, '/scan'))
          YfQuietButton(
            label: w('Scan its code'),
            icon: Ph.qrCode,
            onPage: true,
            onTap: () async {
              final s = await context.push<String>('/scan?give=1');
              if (s != null && mounted) _take(s);
            },
          ),
        YfField(
          controller: _code,
          hint: w('Or paste its link here'),
          icon: Ph.link,
          onSubmitted: _take,
          trailing: YfIconButton(icon: Ph.check, label: w('Open it'), onTap: () => _take(_code.text)),
        ),
      ],
    );
  }
}

/// Hunting: one riddle at a time, warmer and colder, and a knock when it is found.
class HuntPlayPage extends ConsumerStatefulWidget {
  const HuntPlayPage({super.key, this.link = ''});
  final String link;
  @override
  ConsumerState<HuntPlayPage> createState() => _HuntPlayPageState();
}

class _HuntPlayPageState extends ConsumerState<HuntPlayPage> with OnMap {
  late final MeNow _me = ref.read(meProvider.notifier);
  double? _first, _last;
  bool _warm = true, _just = false;

  @override
  void initState() {
    super.initState();
    _me.need(this, Need.move);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (Hunt.read(widget.link) case final h?) keepPlayed(ref, h);
      if (ref.read(meProvider).no != NoHere.none) _me.ask();
      _look();
    });
  }

  @override
  void dispose() {
    Future.microtask(() => _me.done(this));
    super.dispose();
  }

  @override
  List<String> get overlays => const ['pins'];

  /// Only what is found is on the map.
  @override
  void drawOnMap() {
    final h = ref.read(playedHunt);
    hands.mark([for (final (i, c) in h.clues.take(h.found).indexed) Pin(c.at, icon: '${i + 1}')]);
  }

  void _look() {
    final h = ref.read(playedHunt), here = ref.read(meProvider).here;
    if (h.done || h.clues.isEmpty || here == null || here.old) return;
    final d = metresBetween(here.at, h.clues[h.found].at);
    if (d <= huntNear + (here.off / 2).clamp(0, 15)) {
      Knock.long();
      _first = _last = null;
      keepPlayed(ref, h.copy(found: h.found + 1));
      setState(() => _just = true);
      return redraw();
    }
    _first ??= d;
    if (_last == null || (d - _last!).abs() > 6) {
      setState(() {
        if (_last != null) _warm = d < _last!;
        _last = d;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(meProvider.select((m) => m.here), (_, _) => _look());
    ref.listen(playedHunt, (_, _) => redraw());
    final p = context.yf, h = ref.watch(playedHunt), no = ref.watch(meProvider.select((m) => m.no != NoHere.none));
    final d = _last, share = d == null ? 0.0 : (1 - (d - huntNear) / ((_first ?? d) + 60)).clamp(0.02, 1.0).toDouble();
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Treasure hunt')),
          if (h.clues.isNotEmpty)
            Text(
              h.done ? w('You found all of them!') : w('{n} of {all} found', {'n': h.found, 'all': h.clues.length}),
              style: YfType.strong.copyWith(color: p.inkSoft),
            ),
        ],
      ),
      children: [
        if (h.clues.isEmpty)
          CalmCard(
            w('There is no hunt here yet.'),
            icon: Ph.compass,
            action: w('Make one'),
            onAction: () => context.pushReplacement('/hunt'),
          )
        else if (h.done) ...[
          Icon(Ph.gift, size: 72, color: p.ink),
          Text(
            h.prize.isEmpty ? w('Well done.') : h.prize,
            textAlign: TextAlign.center,
            style: YfType.headline.copyWith(color: p.ink),
          ),
          YfQuietButton(
            label: w('Hunt again'),
            icon: Ph.arrowCounterClockwise,
            onPage: true,
            onTap: () => keepPlayed(ref, h.copy(found: 0)),
          ),
        ] else ...[
          if (_just) Text(w('Found! Here is the next one:'), style: YfType.strong.copyWith(color: p.ink)),
          YfCard(
            child: Text(h.clues[h.found].riddle, style: YfType.heading.copyWith(color: p.ink)),
          ),
          if (no)
            YfPrimaryButton(label: w('Use my location'), icon: Ph.crosshair, onTap: () => _me.ask())
          else if (d != null) ...[
            Text(
              d < 60
                  ? w('Hot! Look around you.')
                  : _warm
                  ? w('Warmer')
                  : w('Colder'),
              style: YfType.headline.copyWith(color: p.ink),
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(YfRadii.pill),
              child: LinearProgressIndicator(value: share, minHeight: 10, color: p.accent, backgroundColor: p.raised),
            ),
          ] else
            Text(w('Waiting for your place …'), style: YfType.body.copyWith(color: p.inkSoft)),
        ],
      ],
    );
  }
}
