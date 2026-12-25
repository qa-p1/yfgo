import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/entries.dart';
import '../core/errors.dart';
import '../core/link/live.dart';
import '../core/location.dart';
import '../core/net/client.dart';
import '../core/open.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';

/// Whether the page that opens the link in a browser is there. Asked once an hour at most.
final linkPageProvider = FutureProvider.autoDispose<bool>((ref) async {
  try {
    final a = await ref
        .read(clientProvider)
        .get(Uri.parse(LiveRoom.page), why: Why.together, keep: const Duration(hours: 1));
    return a.status == 200;
  } on Object {
    return false;
  }
}, retry: (_, _) => null);

/// What is sent to somebody: the link, and where it opens.
String invitation(LiveRoom r, Amounts a, {required bool page, Point? at}) {
  final until = a.hour(r.until);
  final first = switch (r.what) {
    RoomFor.meet => w('Let us meet: {name}, {t}.', {
      'name': r.title.isEmpty ? r.spot?.title ?? '' : r.title,
      't': r.at > 0 ? '${a.day(r.at)} ${a.hour(r.at)}' : until,
    }),
    RoomFor.draw => w('Draw with me on the map.'),
    _ => r.arrival ? w('Follow my way until I am there.') : w('You see where I am until {t}.', {'t': until}),
  };
  return [
    first,
    r.link,
    if (!page) w('Open it in yfgo: copy the link and paste it into the search.'),
    // A place that every phone opens, for whoever has no yfgo.
    if (!page && r.spot != null)
      'https://www.openstreetmap.org/?mlat=${r.spot!.at.$2.toStringAsFixed(5)}&mlon=${r.spot!.at.$1.toStringAsFixed(5)}#map=17'
    else if (!page && at != null)
      w('Now I am here: {link}', {
        'link':
            'https://www.openstreetmap.org/?mlat=${at.$2.toStringAsFixed(5)}&mlon=${at.$1.toStringAsFixed(5)}#map=17',
      }),
  ].join('\n');
}

/// "Share where I am": for how long, and with whom.
class SharePage extends ConsumerStatefulWidget {
  const SharePage({super.key});
  @override
  ConsumerState<SharePage> createState() => _SharePageState();
}

class _SharePageState extends ConsumerState<SharePage> {
  late final _name = TextEditingController(text: ref.read(settingsProvider.notifier).get(liveName));
  final _link = TextEditingController();

  /// Less than 0: until you are there.
  late int _minutes = ref.read(goalProvider) == null ? 60 : -1;

  @override
  void dispose() {
    _name.dispose();
    _link.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    FocusScope.of(context).unfocus();
    if (ref.read(settingsProvider.notifier).get(onlyOffline)) {
      return showYfToast(context, w('"Only offline" is on. Sharing needs the internet.'));
    }
    final no = await ref.read(meProvider.notifier).ask();
    if (!mounted) return;
    if (no != NoHere.none) return showYfToast(context, w('yfgo may not know where you are. Allow it in the settings.'));
    final goal = ref.read(goalProvider), there = _minutes < 0;
    final r = ref
        .read(liveProvider.notifier)
        .start(
          time: there ? const Duration(hours: 12) : Duration(minutes: _minutes),
          arrival: there,
          spot: there ? goal?.to : null,
        );
    unawaited(context.push('/live', extra: r.secret));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, live = ref.watch(liveProvider), goal = ref.watch(goalProvider);
    final a = ref.watch(amountsProvider);
    ref.watch(linkPageProvider);
    return MapPage(
      head: PageTop(w('Share where I am')),
      bottom: YfPrimaryButton(label: w('Make a link'), icon: Ph.shareNetwork, onTap: _start),
      children: [
        if (live.rooms.isNotEmpty)
          YfCard.rows([
            for (final r in live.rooms)
              YfRow(
                icon: roomIcon(r),
                title: roomTitle(r),
                detail: w('until {t}', {'t': a.hour(r.until)}),
                onTap: () => context.push('/live', extra: r.secret),
              ),
          ]),
        YfChips<int>(
          value: _minutes,
          choices: [
            YfChoice(15, w('{n} minutes', {'n': 15})),
            YfChoice(60, w('One hour')),
            YfChoice(180, w('{n} hours', {'n': 3})),
            YfChoice(480, w('{n} hours', {'n': 8})),
            YfChoice(1440, w('One day')),
            if (goal != null) YfChoice(-1, w('Until I am there')),
          ],
          onChanged: (x) => setState(() => _minutes = x),
        ),
        YfField(
          controller: _name,
          hint: w('Your name for the others'),
          icon: Ph.user,
          onPage: true,
          onChanged: (x) => ref.read(settingsProvider.notifier).put(liveName, x.trim()),
          onSubmitted: (_) => FocusScope.of(context).unfocus(),
        ),
        YfCard.rows([
          if (hasPage(ref, '/safe/walk'))
            YfRow(
              icon: Ph.personSimpleWalk,
              title: w('Walk with me'),
              detail: w('Somebody follows your way home, and yfgo asks whether all is well'),
              onTap: () => context.push('/safe/walk'),
            ),
          YfRow(
            icon: Ph.usersThree,
            title: w('Meet somewhere'),
            detail: w('A place and a time, and everybody sees who is late'),
            onTap: () => context.push('/meet'),
          ),
          YfRow(
            icon: Ph.arrowsInLineHorizontal,
            title: w('Meet in the middle'),
            detail: w('The fairest place for everybody'),
            onTap: () => context.push('/middle'),
          ),
          YfRow(
            icon: Ph.pencilSimple,
            title: w('Draw together'),
            detail: w('Point and draw on the same map while you talk'),
            onTap: () {
              final r = ref
                  .read(liveProvider.notifier)
                  .start(time: const Duration(hours: 4), what: RoomFor.draw, shows: false);
              context.push('/live', extra: r.secret);
            },
          ),
        ]),
        YfField(
          controller: _link,
          hint: w('Paste a link that you got'),
          icon: Ph.link,
          onPage: true,
          onSubmitted: (x) {
            FocusScope.of(context).unfocus();
            openLive(context, ref, x);
          },
        ),
        YfQuietButton(
          label: w('Open the link'),
          onPage: true,
          onTap: () async {
            FocusScope.of(context).unfocus();
            var text = _link.text;
            if (text.trim().isEmpty) text = (await Clipboard.getData('text/plain'))?.text ?? '';
            if (context.mounted) openLive(context, ref, text);
          },
        ),
        Text(
          w('Sealed on your phone. Open relays pass it on and cannot read it. No account, and it ends by itself.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}

/// Opens the room of a link, or says that it is none.
void openLive(BuildContext context, WidgetRef ref, String text) {
  final r = ref.read(liveProvider.notifier).join(text);
  if (r == null) return showYfToast(context, w('This is no link of somebody who shares.'));
  context.push('/live', extra: r.secret);
}

IconData roomIcon(LiveRoom r) => switch (r.what) {
  RoomFor.meet => Ph.usersThree,
  RoomFor.draw => Ph.pencilSimple,
  RoomFor.walk => Ph.personSimpleWalk,
  _ => Ph.broadcast,
};

String roomTitle(LiveRoom r) => r.title.isNotEmpty
    ? r.title
    : switch (r.what) {
        RoomFor.meet => r.spot?.title ?? w('Meeting'),
        RoomFor.draw => w('Drawing together'),
        RoomFor.walk => w('Walk with me'),
        _ => r.mine ? w('Others see where you are') : w('Somebody shares with you'),
      };

/// Sends the link with the share window of the device.
Future<void> invite(BuildContext context, WidgetRef ref, LiveRoom r) async {
  final a = ref.read(amountsProvider), at = ref.read(meProvider).at;
  final page = await ref.read(linkPageProvider.future).catchError((Object e) => AppFailure.of(e).stopped);
  if (context.mounted)
    await sendOut(
      context,
      text: invitation(r, a, page: page, at: at),
    );
}

/// On the start page while something is shared: one always sees that it is on.
class LiveRuns extends ConsumerWidget {
  const LiveRuns({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(liveProvider), a = ref.watch(amountsProvider);
    if (live.rooms.isEmpty) return const SizedBox.shrink();
    return YfCard.rows([
      for (final r in live.rooms)
        YfRow(
          icon: roomIcon(r),
          title: roomTitle(r),
          detail: [
            if (live.of(r.secret).isNotEmpty) live.of(r.secret).map((x) => x.says).join(', '),
            w('until {t}', {'t': a.hour(r.until)}),
          ].join(', '),
          trailing: YfIconButton(
            icon: Ph.stopCircle,
            label: w('Stop'),
            onTap: () => ref.read(liveProvider.notifier).stop(r.secret),
          ),
          onTap: () => context.push('/live', extra: r.secret),
        ),
    ]);
  }
}

/// How long until, in words that count down.
String inTime(int until, Amounts a) =>
    until <= Clock.unix ? w('now') : w('in {time}', {'time': a.time((until - Clock.unix).toDouble())});
