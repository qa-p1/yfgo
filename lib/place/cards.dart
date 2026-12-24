import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/hours.dart';
import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/bridge/api/sky.dart';
import '../core/bridge/api/stop.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/hours.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/speak.dart';
import '../core/spot.dart';
import '../core/ui/chip.dart';
import '../core/ui/net_picture.dart';
import '../core/weather.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/kinds.dart';
import '../map/ui/place_row.dart';
import '../world/regions.dart';
import '../world/tile_at.dart';
import 'best_time.dart';
import 'facts.dart' show day;
import 'info.dart';
import 'place.dart';
import 'reviews.dart';
import 'wiki.dart';

/// "Closes at 17:30, you arrive at 17:41", with something that is open longer close by. Only when it matters.
class LateCard extends ConsumerWidget {
  const LateCard({super.key, required this.spot, required this.trip});
  final Spot spot;
  final WayThere? trip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = spot.about!, a = ref.watch(amountsProvider), h = OpenHours.of(p.hours, p.lon, p.lat);
    if (h == null) return const SizedBox.shrink();
    final now = Clock.unix, there = arrival(trip), z = OpenHours.zone(p.lon, p.lat, now);
    final v = h.advice(leave: now, arrive: there);
    String t(int unix) => a.hour(unix, zone: z);
    final says = switch (v.kind) {
      YfAdviceKind.late_ => w('Closes at {close}, you arrive at {there}.', {'close': t(v.at!), 'there': t(there)}),
      YfAdviceKind.tight when v.minutes < 40 => w('Closes at {close}. You have {n} minutes there.', {
        'close': t(v.at!),
        'n': v.minutes,
      }),
      YfAdviceKind.early when trip != null => w('Opens at {open}, you would be there at {there}.', {
        'open': t(v.opens!),
        'there': t(there),
      }),
      YfAdviceKind.closed when trip != null => w('Closed when you arrive at {there}.', {'there': t(there)}),
      _ => null,
    };
    if (says == null) return const SizedBox.shrink();
    final other = ref.watch(openInsteadProvider((spot, there))).value;
    final until = other == null
        ? null
        : OpenHours.say(other.place.hours, other.place.lon, other.place.lat, a, when: there);
    return YfCard(
      color: context.yf.warnSoft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(says, style: YfType.strong.copyWith(color: context.yf.warn)),
          if (other != null)
            YfPress(
              onTap: () => Place.open(context, Spot.of(other.place)),
              radius: YfRadii.badge,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: YfSize.minTap),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    w('Open then and close by: {place}, {way}, {until}', {
                      'place': Spot.of(other.place).title,
                      'way': a.way(other.metres),
                      'until': until?.rest ?? '',
                    }),
                    style: YfType.body.copyWith(color: context.yf.ink),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The nearest place of the same kind that is open at a moment, and an hour longer.
final openInsteadProvider = FutureProvider.autoDispose.family<YfNear?, (Spot, int)>((ref, ask) async {
  final (s, at) = ask;
  final index = (await ref.watch(engineProvider.future)).index;
  if (index == null) return null;
  final l = await index.near(
    lon: s.at.$1,
    lat: s.at.$2,
    only: YfFilter(flags: const [], open: false, kinds: [s.kind]),
    within: 4000,
    most: 60,
    when: at,
  );
  return l
      .where((n) => n.place.id != s.id && n.place.name.isNotEmpty)
      .where((n) => openNow(n.place, when: at) && openNow(n.place, when: at + 3600))
      .firstOrNull;
});

/// Wikipedia in two sentences, then the whole article, and read aloud.
class StoryCard extends ConsumerWidget {
  const StoryCard({super.key, required this.spot});
  final Spot spot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(storyProvider(spot)), story = s.value?.story, p = context.yf;
    if (story == null) return const SizedBox.shrink();
    return YfCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Text(story.short, style: YfType.body.copyWith(color: p.ink)),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ReadAloud(text: story.text, language: story.language),
              MapChip(
                icon: Ph.bookOpenText,
                label: w('Whole story'),
                raised: true,
                onTap: () => context.push('/place/story', extra: story),
              ),
              Text('Wikipedia, CC BY-SA', style: YfType.small.copyWith(color: p.inkSoft)),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Read it to me", and "Stop" while it reads. Not there when the device has no voice.
class ReadAloud extends StatefulWidget {
  const ReadAloud({super.key, required this.text, required this.language});
  final String text, language;
  @override
  State<ReadAloud> createState() => _ReadAloudState();
}

class _ReadAloudState extends State<ReadAloud> {
  late final Future<bool> _can = Speak.can();

  @override
  void dispose() {
    if (Speak.now.value == widget.text) Speak.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _can,
    builder: (context, can) => can.data != true
        ? const SizedBox.shrink()
        : ValueListenableBuilder(
            valueListenable: Speak.now,
            builder: (context, now, _) => MapChip(
              icon: now == widget.text ? Ph.stop : Ph.speakerHigh,
              label: now == widget.text ? w('Stop') : w('Read it to me'),
              raised: true,
              onTap: () => now == widget.text ? Speak.stop() : Speak.say(widget.text, language: widget.language),
            ),
          ),
  );
}

/// When it is cool, open, and the light is right.
class BestTimeCard extends ConsumerWidget {
  const BestTimeCard({super.key, required this.spot});
  final Spot spot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kind = Kinds.of(spot.kind);
    final outside =
        const {'park', 'nature', 'faith'}.contains(kind.group) ||
        (kind.group == 'sight' && !const {'museum', 'gallery'}.contains(kind.id)) ||
        kind.id == 'zoo' ||
        kind.id == 'theme_park';
    if (!outside && !const {'museum', 'gallery', 'market'}.contains(kind.id)) return const SizedBox.shrink();
    final a = ref.watch(amountsProvider), at = spot.at, z = OpenHours.zone(at.$1, at.$2, Clock.unix);
    final hours = hoursOf(spot.about?.hours ?? '', at);
    // Nobody is sent to a closed museum: without hours only the light outside can say something.
    if (hours == null && !outside) return const SizedBox.shrink();
    final weather = ref.watch(weatherProvider(weatherAt(at))).value;
    final shade = ref.watch(shadeProvider(at)).value;
    final b = bestTime(
      at,
      now: Clock.unix,
      hours: hours,
      weather: weather,
      outside: outside,
      inShade: shade == null
          ? null
          : (when) => shade.inShade(
              lon: at.$1,
              lat: at.$2,
              sun: yfSun(lon: at.$1, lat: at.$2, when: when),
            ),
    );
    final p = context.yf, best = b.from;
    if (best == null) return const SizedBox.shrink();
    final other = (best + z) ~/ 86400 != (Clock.unix + z) ~/ 86400;
    return YfCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Text(w('Best time to go'), style: YfType.strong.copyWith(color: p.ink)),
              YfPill(
                '${other ? '${w('Tomorrow')} ' : ''}${a.hour(best, zone: z)} ${w('to')} ${a.hour(b.to!, zone: z)}',
                icon: Ph.sunHorizon,
                accent: true,
              ),
            ],
          ),
          ExcludeSemantics(
            child: SizedBox(
              height: 54,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: 2,
                children: [
                  for (final h in b.hours)
                    Expanded(
                      child: FractionallySizedBox(
                        alignment: Alignment.bottomCenter,
                        heightFactor: h.good == 0 ? 0.08 : 0.14 + 0.86 * h.good,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: h.good == 0
                                ? p.line
                                : h.at + 3600 > best && h.at < b.to!
                                ? p.accent
                                : Color.alphaBlend(p.accent.withValues(alpha: 0.32), p.surface),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          PlainRow.underText(
            context,
            [
              if (b.why.isNotEmpty) '${b.why.join(', ')}.'.replaceFirstMapped(RegExp('^.'), (m) => m[0]!.toUpperCase()),
              if (b.sun != null) w('Sunset at {t}.', {'t': a.hour(b.sun!, zone: z)}),
              b.withWeather ? w('By sun, hours and forecast.') : w('By sun and hours. The forecast is not known now.'),
              if (hours == null) w('Its hours are not known.'),
            ].join(' '),
            lines: 5,
          ),
        ],
      ),
    );
  }
}

/// The buildings around a point, for its shade.
final shadeProvider = FutureProvider.autoDispose.family<YfBuildings?, Point>((ref, at) async {
  final tiles = (await ref.watch(engineProvider.future)).tiles;
  if (tiles == null) return null;
  final (x, y) = tileOf(at, 15);
  final l = <YfPieceAt>[];
  for (final dx in const [-1, 0, 1]) {
    for (final dy in const [-1, 0, 1]) {
      final b = await tiles.get_(z: 15, x: x + dx, y: y + dy);
      if (b != null) l.add(YfPieceAt(z: 15, x: x + dx, y: y + dy, bytes: b));
    }
  }
  return l.isEmpty ? null : YfBuildings.fromPieces(pieces: l);
});

/// Your own photos and those of Commons, each with who made it.
class PhotosCard extends ConsumerWidget {
  const PhotosCard({super.key, required this.spot});
  final Spot spot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = ref.watch(photosProvider(spot)), own = ref.watch(yourPlaceProvider(spot))?.photos ?? const <String>[];
    final photos = l.value ?? const <Photo>[];
    if (own.isEmpty && photos.isEmpty) {
      if (l.isLoading) return const SizedBox(height: 132, child: _PhotoFields());
      if (l.error case final e?) {
        // Only for places that surely have some.
        if ((spot.about?.wikidata ?? '').isEmpty) return const SizedBox.shrink();
        return PlainRow.underText(
          context,
          e is OnlyOffline ? w('Photos need the internet, and "Only offline" is on.') : w('Photos need the internet.'),
          lines: 2,
        );
      }
      return const SizedBox.shrink();
    }
    final all = [for (final o in own) _One.own(o), for (final p in photos) _One.net(p)];
    return SizedBox(
      height: 132,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: all.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) => YfPress(
          onTap: () => context.push('/place/photos', extra: (spot, i)),
          radius: YfRadii.card,
          label: all[i].photo == null ? w('Your photo') : w('Photo by {who}', {'who': all[i].photo!.author}),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(YfRadii.card),
            child: SizedBox(width: i == 0 ? 190 : 132, height: 132, child: all[i].small()),
          ),
        ),
      ),
    );
  }
}

class _PhotoFields extends StatelessWidget {
  const _PhotoFields();
  @override
  Widget build(BuildContext context) => Row(
    spacing: 8,
    children: [
      for (final flex in const [3, 2])
        Expanded(
          flex: flex,
          child: DecoratedBox(
            decoration: BoxDecoration(color: context.yf.surface, borderRadius: BorderRadius.circular(YfRadii.card)),
            child: const SizedBox.expand(),
          ),
        ),
    ],
  );
}

class _One {
  const _One.own(this.file) : photo = null;
  const _One.net(Photo this.photo) : file = null;
  final String? file;
  final Photo? photo;
  File get _file => File('${Folder.folder('photos').path}/$file');
  Widget small() => photo != null
      ? NetPicture(photo!.small, label: photo!.title)
      : Image.file(_file, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.expand());
  Widget large() => photo != null
      ? NetPicture(photo!.large, label: photo!.title, fit: BoxFit.contain)
      : Image.file(_file, errorBuilder: (_, _, _) => const SizedBox.expand());
}

/// The photos one by one, large, with who made each and what may be done with it.
class PhotosPage extends ConsumerStatefulWidget {
  const PhotosPage({super.key, required this.spot, this.first = 0});
  final Spot spot;
  final int first;
  @override
  ConsumerState<PhotosPage> createState() => _PhotosPageState();
}

class _PhotosPageState extends ConsumerState<PhotosPage> {
  late final _pages = PageController(initialPage: widget.first);
  late int _at = widget.first;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final own = ref.watch(yourPlaceProvider(widget.spot))?.photos ?? const <String>[];
    final all = [
      for (final o in own) _One.own(o),
      for (final p in ref.watch(photosProvider(widget.spot)).value ?? const <Photo>[]) _One.net(p),
    ];
    final p = context.yf, now = all.elementAtOrNull(_at.clamp(0, math.max(0, all.length - 1)));
    return Material(
      color: p.bg,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
              child: Row(
                children: [
                  YfIconButton(icon: Ph.x, label: w('Close'), onTap: () => Navigator.of(context).maybePop()),
                  Expanded(
                    child: Text(
                      widget.spot.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: YfType.strong.copyWith(color: p.ink),
                    ),
                  ),
                  if (now?.file != null)
                    YfIconButton(
                      icon: Ph.trash,
                      label: w('Remove your photo'),
                      onTap: () async {
                        await ref.read(yourPlaces).set(widget.spot, {
                          'photos': [
                            for (final o in own)
                              if (o != now!.file) o,
                          ],
                        });
                        if (context.mounted && all.length < 2) Navigator.of(context).pop();
                      },
                    )
                  else
                    const SizedBox(width: YfSize.minTap),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pages,
                onPageChanged: (i) => setState(() => _at = i),
                children: [for (final o in all) InteractiveViewer(maxScale: 6, child: Center(child: o.large()))],
              ),
            ),
            if (now?.photo case final Photo f)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
                child: PlainRow(
                  lead: const YfBadge(Ph.camera),
                  title: PlainRow.titleText(context, f.author, lines: 1),
                  under: PlainRow.underText(
                    context,
                    [f.licence, if (f.date.isNotEmpty) f.date, 'Wikimedia Commons'].join(', '),
                  ),
                  trailing: f.page.isEmpty
                      ? null
                      : YfIconButton(
                          icon: Ph.arrowSquareOut,
                          label: w('Open its page'),
                          onTap: () => launchUrl(Uri.parse(f.page), mode: LaunchMode.externalApplication).ignore(),
                        ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.all(18),
                child: PlainRow.underText(context, w('Your photo. Only you see it.')),
              ),
          ],
        ),
      ),
    );
  }
}

/// Reviews nobody owns, and the place to write one.
class ReviewsCard extends ConsumerWidget {
  const ReviewsCard({super.key, required this.spot});
  final Spot spot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = ref.watch(reviewsProvider(spot)), p = context.yf, l = r.value ?? const <Review>[];
    final stars = [for (final x in l) ?x.stars];
    final mean = stars.isEmpty ? null : stars.reduce((a, b) => a + b) / stars.length;
    final a = ref.watch(amountsProvider);
    return YfCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(w('Open reviews'), style: YfType.strong.copyWith(color: p.ink)),
              ),
              if (mean != null) YfPill(a.number(mean, 1), icon: PhFill.star, accent: true),
            ],
          ),
          if (r.isLoading && !r.hasValue)
            PlainRow.underText(context, w('Asking Mangrove'))
          else if (r.hasError)
            PlainRow.underText(
              context,
              r.error is OnlyOffline
                  ? w('Reviews need the internet, and "Only offline" is on.')
                  : w('Reviews need the internet.'),
              lines: 2,
            )
          else if (l.isEmpty)
            PlainRow.underText(
              context,
              w('Nobody has written an open review yet. yfgo does not show ratings that are not open.'),
              lines: 3,
            ),
          for (final x in l.take(3)) ReviewLine(x),
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: YfQuietButton(
                  label: w('Write one'),
                  icon: Ph.pencilSimple,
                  onTap: () => showYfSheet<void>(context, builder: (_) => WriteReview(spot: spot)),
                ),
              ),
              if (l.length > 3)
                Expanded(
                  child: YfQuietButton(
                    label: wn(l.length, '{n} review', 'All {n}'),
                    onTap: () => showYfSheet<void>(
                      context,
                      builder: (context) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        spacing: 16,
                        children: [for (final x in l) ReviewLine(x)],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Text(w('From Mangrove, CC BY 4.0'), style: YfType.small.copyWith(color: p.inkSoft)),
        ],
      ),
    );
  }
}

class ReviewLine extends StatelessWidget {
  const ReviewLine(this.review, {super.key});
  final Review review;
  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 3,
      children: [
        if (review.stars != null)
          Semantics(
            label: w('{n} of 5', {'n': review.stars!.toStringAsFixed(1)}),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 1; i <= 5; i++)
                  Icon(i <= review.stars!.round() ? PhFill.star : Ph.star, size: 14, color: p.accentText),
              ],
            ),
          ),
        if (review.text.isNotEmpty) Text(review.text, style: YfType.body.copyWith(color: p.ink)),
        Text(
          [review.mine ? w('You') : (review.by.isEmpty ? w('Somebody') : review.by), day(review.when)].join(', '),
          style: YfType.small.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}

/// Writes an open review. It is public, so that is said before it is sent.
class WriteReview extends ConsumerStatefulWidget {
  const WriteReview({super.key, required this.spot});
  final Spot spot;
  @override
  ConsumerState<WriteReview> createState() => _WriteReviewState();
}

class _WriteReviewState extends ConsumerState<WriteReview> {
  final _text = TextEditingController(), _name = TextEditingController();
  int _stars = 0;
  bool _busy = false;
  String? _failed;

  @override
  void dispose() {
    _text.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      await ref
          .read(reviewWriter)
          .write(widget.spot, stars: _stars == 0 ? null : _stars, text: _text.text, name: _name.text);
      if (!mounted) return;
      ref.invalidate(reviewsProvider(widget.spot));
      Navigator.of(context).pop();
      showYfToast(context, w('Sent. Everybody can read it now.'));
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = AppFailure.of(e).say;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: 14,
    children: [
      Text(widget.spot.title, style: YfType.heading.copyWith(color: context.yf.ink)),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 1; i <= 5; i++)
            YfIconButton(
              icon: i <= _stars ? PhFill.star : Ph.star,
              iconColor: context.yf.accent,
              size: 52,
              label: wn(i, '{n} star', '{n} stars'),
              onTap: () => setState(() => _stars = i),
            ),
        ],
      ),
      YfField(controller: _text, hint: w('What should others know?'), lines: 4, onChanged: (_) => setState(() {})),
      YfField(controller: _name, hint: w('A name, if you like')),
      PlainRow.underText(
        context,
        w('It is public and stays public, under CC BY 4.0. It is signed with a key on this device. No account.'),
        lines: 4,
      ),
      if (_failed != null) Text(_failed!, style: YfType.strong.copyWith(color: context.yf.warn)),
      YfPrimaryButton(
        label: w('Send as an open review'),
        busy: _busy,
        onTap: _stars == 0 && _text.text.trim().isEmpty ? null : _send,
      ),
    ],
  );
}

/// Others of the same kind, close by, with the ones that are open first.
class SimilarCard extends ConsumerWidget {
  const SimilarCard({super.key, required this.spot, required this.point});
  final Spot spot;
  final bool point;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = ref.watch(similarProvider((spot, point))).value ?? const <Similar>[], a = ref.watch(amountsProvider);
    if (l.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: YfSpace.blocks,
      children: [
        YfSection(point ? w('Right here') : w('Like this, nearby')),
        RowsCard([
          for (final s in l)
            PlaceRow(
              Spot.of(s.place),
              metres: s.metres,
              said: [
                if (s.walk != null) w('{t} on foot', {'t': a.time(s.walk!)}),
                if (s.longer) w('open longer'),
              ].join(', ').ifEmpty,
              onTap: () => Place.open(context, Spot.of(s.place)),
            ),
        ]),
      ],
    );
  }
}

extension on String {
  String? get ifEmpty => isEmpty ? null : this;
}

class Similar {
  const Similar(this.place, this.metres, {this.walk, this.longer = false});
  final YfPlace place;
  final double metres;

  /// Seconds over the streets.
  final double? walk;

  /// Open when this one is closed already.
  final bool longer;
}

/// Same kind, and shared facts, by walking time. Around a point: whatever is right there.
final similarProvider = FutureProvider.autoDispose.family<List<Similar>, (Spot, bool)>((ref, ask) async {
  final (s, point) = ask;
  final e = await ref.watch(engineProvider.future), index = e.index;
  if (index == null || Kinds.of(s.kind).group == 'area') return const [];
  final l = await index.near(
    lon: s.at.$1,
    lat: s.at.$2,
    only: YfFilter(flags: const [], open: false, kinds: point ? const [] : [s.kind]),
    within: point ? 250 : 5000,
    most: point ? 12 : 30,
    when: Clock.unix,
  );
  final mine = {...?s.about?.flags}, food = _cuisine(s.about);
  int same(YfPlace p) => p.flags.where(mine.contains).length + (_cuisine(p).any(food.contains) ? 2 : 0);
  final fine = l
      .where((n) => n.place.id != s.id && n.place.name.isNotEmpty && n.place.name != s.name)
      .where((n) => point || !closedNow(n.place))
      .toList();
  // What is alike is worth some hundred metres more.
  if (!point) fine.sort((a, b) => (a.metres - same(a.place) * 250).compareTo(b.metres - same(b.place) * 250));
  final names = <String>{}, best = fine.where((n) => names.add(n.place.name)).take(4).toList();
  if (best.isEmpty) return const [];
  List<double>? t;
  try {
    final r = await e.roads?.table(
      stops: [s.at, for (final n in best) (n.place.lon, n.place.lat)],
      by: YfBy.walk,
      stop: YfStop(),
    );
    t = r?.toList();
  } on Object {
    t = null;
  }
  final end = OpenHours.of(s.about?.hours ?? '', s.at.$1, s.at.$2)?.now(when: Clock.unix);
  final closes = end?.open == YfOpen.yes ? end?.until : null;
  final out = [
    for (final (i, n) in best.indexed)
      Similar(
        n.place,
        n.metres,
        walk: t == null || t[i + 1] > 7200 ? null : t[i + 1],
        longer: closes != null && openNow(n.place, when: closes + 1800),
      ),
  ];
  return point ? out : (out..sort((a, b) => (a.walk ?? a.metres).compareTo(b.walk ?? b.metres)));
});

List<String> _cuisine(YfPlace? p) =>
    p?.more.where((m) => m.$1 == 'cuisine').firstOrNull?.$2.split(RegExp(r'\s*[;,]\s*')) ?? const [];
