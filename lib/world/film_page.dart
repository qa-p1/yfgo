import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/folder.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import 'film.dart';

/// Flies along a trip or a ride, day by day, and stops where a photo was taken.
class FilmPage extends ConsumerStatefulWidget {
  const FilmPage({super.key, required this.film});
  final Film film;
  @override
  ConsumerState<FilmPage> createState() => _FilmPageState();
}

class _FilmPageState extends ConsumerState<FilmPage> with OnMap {
  static const _tick = Duration(milliseconds: 250);
  late final List<Along> _ways = [for (final c in widget.film.chapters) Along(c.line)];
  Timer? _timer;
  int _chapter = 0, _seen = -1;
  double _gone = 0, _bearing = 0, _speed = 1;

  /// Ticks that the camera rests at a place.
  int _rests = 0;
  bool _over = false;

  Chapter get _now => widget.film.chapters[_chapter];
  bool get _runs => _timer != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _begin(0) : null);
  }

  @override
  void dispose() {
    _timer?.cancel();
    WakelockPlus.disable().ignore();
    super.dispose();
  }

  /// A day takes about half a minute, however long it was: the camera is higher and quicker on long ones.
  double get _pace => math.max(_ways[_chapter].all / 30, 12) * _speed;
  double get _zoom {
    final m = _ways[_chapter].all;
    return m <= 0 ? 15.5 : (19.6 - math.log(math.max(m, 800)) / math.ln2 * 0.42).clamp(5.5, 16.2);
  }

  void _begin(int chapter) {
    _timer?.cancel();
    _timer = null;
    setState(() {
      _chapter = chapter;
      _gone = 0;
      _seen = -1;
      _over = false;
      // Time to read the title and to fly there.
      _rests = 9;
    });
    final l = _now.line;
    _bearing = l.length > 1 ? bearingTo(l.first, _ways[chapter].at(math.min(_ways[chapter].all, _pace * 2)).$1) : 0;
    hands.fly(l.first, zoom: _zoom, pitch: 55, bearing: _bearing);
    redraw();
    _play();
  }

  void _play() {
    if (_over) return _begin(0);
    WakelockPlus.enable().catchError((Object e) => Log.say('awake', '${e.runtimeType}')).ignore();
    setState(() => _timer = Timer.periodic(_tick, (_) => _on()));
  }

  void _pause() {
    _timer?.cancel();
    WakelockPlus.disable().ignore();
    setState(() => _timer = null);
  }

  void _on() {
    if (!mounted || !onTop) return;
    if (_rests > 0) {
      _rests--;
      return;
    }
    final way = _ways[_chapter], last = _gone;
    _gone += _pace * _tick.inMilliseconds / 1000;
    final (at, i) = way.at(_gone);
    final next = _seen + 1;
    if (next < _now.stops.length && (_now.stops[next].at <= i || _gone >= way.all)) {
      _seen = next;
      // A place with a photo is looked at longer.
      _rests = _now.quick ? 0 : (_now.stops[next].photos.isNotEmpty ? 12 : 7) ~/ _speed.clamp(0.5, 2);
      setState(() {});
      redraw();
      return;
    }
    if (last >= way.all) {
      if (_chapter + 1 < widget.film.chapters.length) return _begin(_chapter + 1);
      _pause();
      setState(() => _over = true);
      hands.fit([for (final c in widget.film.chapters) ...c.line], pitch: 0).ignore();
      return;
    }
    final ahead = way.at(_gone + _pace * 3).$1;
    if (metresBetween(at, ahead) > 3) {
      final want = bearingTo(at, ahead);
      _bearing = (_bearing + ((want - _bearing + 540) % 360 - 180) * 0.09) % 360;
    }
    hands.glide(at, zoom: _zoom, pitch: 55, bearing: _bearing, time: _tick.inMilliseconds + 40);
  }

  @override
  List<String> get overlays => const ['route', 'pins'];

  @override
  void drawOnMap() => hands
    ..put('route', collection([if (_now.line.length > 1) lineOf(_now.line)]))
    ..mark([
      for (final (i, s) in _now.stops.indexed)
        if (!_now.quick && (i <= _seen || _over))
          Pin(s.spot.at, icon: s.spot.kind, text: s.spot.title, id: 's$i', spot: s.spot),
    ]);

  @override
  Widget build(BuildContext context) {
    final p = context.yf, c = _now, a = ref.watch(amountsProvider);
    final s = _seen >= 0 && _seen < c.stops.length ? c.stops[_seen] : null;
    final photo = s?.photos
        .map((n) => File('${Folder.folder('photos').path}/$n'))
        .where((f) => f.existsSync())
        .firstOrNull;
    return MapPage(
      rest: SheetRest.low,
      onMap: photo == null
          ? null
          : IgnorePointer(
              child: SafeArea(
                child: Align(
                  alignment: AlignmentDirectional.topStart,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 80, 14),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 380),
                      child: ClipRRect(
                        key: ValueKey(photo.path),
                        borderRadius: BorderRadius.circular(YfRadii.card),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 230, maxWidth: 230),
                          child: Image.file(photo, fit: BoxFit.cover, cacheWidth: 700),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(
            widget.film.title,
            actions: [
              YfIconButton(
                icon: _runs ? PhFill.pause : (_over ? Ph.arrowCounterClockwise : PhFill.play),
                label: _runs ? w('Pause') : w('Play'),
                onTap: _runs ? _pause : _play,
              ),
            ],
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            child: Align(
              key: ValueKey('$_chapter $_seen $_over'),
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                _over
                    ? w('That was it.')
                    : s == null
                    ? [c.title, if (c.under.isNotEmpty) c.under].join(', ')
                    : [s.spot.title, if (s.note.isNotEmpty) s.note].join('. '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: YfType.strong.copyWith(color: p.ink),
              ),
            ),
          ),
        ],
      ),
      children: [
        if (widget.film.chapters.length > 1)
          YfChips<int>(
            value: _chapter,
            choices: [for (final (i, c) in widget.film.chapters.indexed) YfChoice(i, c.title)],
            onChanged: _begin,
          ),
        YfChips<double>(
          value: _speed,
          choices: [YfChoice(0.5, w('Slow')), YfChoice(1, w('As usual')), YfChoice(2, w('Quick'))],
          onChanged: (x) => setState(() => _speed = x),
        ),
        Text(
          w('{way} in this part. To send the film, record the screen while it runs.', {
            'way': a.way(_ways[_chapter].all),
          }),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
