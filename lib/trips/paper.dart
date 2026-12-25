import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/words/words.dart';
import '../map/looks/kind_colours.dart';
import '../map/looks/look.dart';
import '../world/drawing.dart';
import '../world/film.dart';
import '../world/pdf_pages.dart';

/// The middle and the width in metres of a map that shows all of [l] with room around it.
(Point, double) frameOf(List<Point> l, double aspect) {
  var (west, south) = l.first;
  var (east, north) = l.first;
  for (final (x, y) in l) {
    west = math.min(west, x);
    east = math.max(east, x);
    south = math.min(south, y);
    north = math.max(north, y);
  }
  final mid = ((west + east) / 2, (south + north) / 2);
  final wide = metresBetween((west, mid.$2), (east, mid.$2)), high = metresBetween((mid.$1, south), (mid.$1, north));
  return (mid, math.max(math.max(wide, high * aspect) * 1.25, 900));
}

/// A trip on paper: a first page with the whole way, then each day with its map, its places, notes and photos.
class PaperTrip {
  PaperTrip({
    required this.name,
    required this.when,
    required this.days,
    required this.hour,
    required this.look,
    required this.photos,
    this.people = const [],
    this.onPart,
  });
  final String name, when;
  final List<Chapter> days;
  final List<String> people;

  /// Writes a time of a chapter as the clock there shows it.
  final String Function(int unix) hour;
  final Look look;

  /// The folder with the photos.
  final String photos;
  final void Function(double part)? onPart;

  static const _wide = 210.0, _high = 297.0, _edge = 15.0, _in = _wide - 2 * _edge;
  final _p = PdfPages(wide: _wide, high: _high);
  late final Color _ink = colourOf(look.text), _paper = colourOf(look.land);

  Future<Uint8List> make() async {
    final all = [for (final d in days) ...d.line];
    final whole = await _map(all, _in / 170);
    await _page((c) {
      if (whole != null) _putMap(c, whole, const Rect.fromLTWH(_edge, _edge, _in, 170), days, numbers: false);
      final t = _text(name, 17, heavy: true, lines: 3);
      t.paint(c, const Offset(_edge, 200));
      final u = _text(when, 6);
      u.paint(c, Offset(_edge, 204 + t.height));
      if (people.isNotEmpty) _text(people.join(', '), 5).paint(c, Offset(_edge, 208 + t.height + u.height));
      _text(credit, 2.6, soft: true).paint(c, const Offset(_edge, _high - 10));
    });
    for (final (i, d) in days.indexed) {
      onPart?.call((i + 0.3) / days.length);
      await _day(d);
      onPart?.call((i + 1) / days.length);
    }
    return _p.done();
  }

  Future<void> _page(void Function(Canvas c) draw) => _p.page((c) {
    c.drawRect(const Rect.fromLTWH(0, 0, _wide, _high), Paint()..color = _paper);
    draw(c);
  });

  /// A page without a map is still a page: nothing stops the book.
  Future<Drawing?> _map(List<Point> l, double aspect) async {
    if (l.isEmpty) return null;
    final (mid, metres) = frameOf(l, aspect);
    try {
      return await Drawing.bring(mid, metres, aspect);
    } on Object catch (e) {
      Log.say('book', 'no map: ${AppFailure.of(e).code}');
      return null;
    }
  }

  Future<void> _day(Chapter d) async {
    const mapHigh = 112.0;
    final map = await _map(d.line, _in / mapHigh);
    final rows = [
      for (final (i, s) in d.stops.indexed)
        (
          i + 1,
          _text(s.come > 0 ? hour(s.come) : '', 4.4, wide: 26),
          _text(s.spot.title, 5, heavy: true, wide: _in - 40, lines: 2),
          s.note.isEmpty ? null : _text(s.note, 4, wide: _in - 40, lines: 12, soft: true),
        ),
    ];
    double tall((int, TextPainter, TextPainter, TextPainter?) r) => r.$3.height + (r.$4?.height ?? 0) + 5;
    var next = 0, first = true;
    while (first || next < rows.length) {
      final from = next, head = first;
      final top = head ? (map == null ? 50.0 : 50 + mapHigh + 9) : _edge + 4;
      var y = top;
      while (next < rows.length && (y + tall(rows[next]) < _high - _edge || next == from)) {
        y += tall(rows[next++]);
      }
      final to = next;
      await _page((c) {
        if (head) {
          final t = _text(d.title, 10, heavy: true, lines: 1);
          t.paint(c, const Offset(_edge, _edge));
          if (d.under.isNotEmpty) _text(d.under, 4.6, soft: true).paint(c, Offset(_edge, _edge + t.height + 1.5));
          if (map != null) _putMap(c, map, const Rect.fromLTWH(_edge, 44, _in, mapHigh), [d]);
        }
        var y = top;
        for (final r in rows.sublist(from, to)) {
          _dot(c, Offset(_edge + 3.6, y + r.$3.height / 2), '${r.$1}');
          r.$2.paint(c, Offset(_edge + 11, y + (r.$3.height - r.$2.height) / 2));
          r.$3.paint(c, Offset(_edge + 38, y));
          r.$4?.paint(c, Offset(_edge + 38, y + r.$3.height + 0.8));
          y += tall(r);
        }
      });
      first = false;
    }
    await _photos(d);
  }

  /// Six photos on a page, each with the name of its place. One that cannot be read is left out.
  Future<void> _photos(Chapter d) async {
    final all = [
      for (final s in d.stops)
        for (final p in s.photos) (File('$photos/$p'), s.spot.title),
    ];
    for (var i = 0; i < all.length; i += 6) {
      final l = <(ui.Image, String)>[];
      try {
        for (final (f, name) in all.skip(i).take(6)) {
          try {
            final code = await ui.instantiateImageCodec(await f.readAsBytes(), targetWidth: 760);
            l.add(((await code.getNextFrame()).image, name));
            code.dispose();
          } on Object catch (e) {
            Log.say('book', 'a photo was left out: ${e.runtimeType}');
          }
        }
        if (l.isEmpty) continue;
        await _page((c) {
          const gap = 6.0, wide = (_in - gap) / 2, high = 78.0;
          for (final (k, (img, name)) in l.indexed) {
            final box = Rect.fromLTWH(
              _edge + (k.isOdd ? wide + gap : 0),
              _edge + (k ~/ 2) * (high + 11),
              l.length == 1 ? _in : wide,
              l.length == 1 ? high * 1.7 : high,
            );
            final size = Size(img.width.toDouble(), img.height.toDouble()),
                fit = applyBoxFit(BoxFit.cover, size, box.size);
            c
              ..save()
              ..clipRRect(RRect.fromRectAndRadius(box, const Radius.circular(3)))
              ..drawImageRect(
                img,
                Alignment.center.inscribe(fit.source, Offset.zero & size),
                box,
                Paint()..filterQuality = FilterQuality.medium,
              )
              ..restore();
            _text(name, 3.6, wide: box.width, lines: 1, soft: true).paint(c, Offset(box.left, box.bottom + 1.6));
          }
        });
      } finally {
        for (final (x, _) in l) {
          x.dispose();
        }
      }
    }
  }

  void _putMap(Canvas c, Drawing d, Rect box, List<Chapter> l, {bool numbers = true}) {
    c
      ..save()
      ..clipRRect(RRect.fromRectAndRadius(box, const Radius.circular(4)))
      ..translate(box.left, box.top)
      ..scale(box.width);
    d.paint(c, look, buildings: d.metres < 6000);
    c.restore();
    Offset at(Point p) => box.topLeft + d.at(p) * box.width;
    c
      ..save()
      ..clipRect(box);
    for (final x in l) {
      if (x.line.length < 2) continue;
      final path = Path()..addPolygon([for (final p in x.line) at(p)], false);
      for (final (wide, colour) in [(2.2, _paper), (1.2, _ink)]) {
        c.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = wide
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = colour,
        );
      }
    }
    for (final x in l) {
      for (final (i, s) in x.stops.indexed) {
        numbers ? _dot(c, at(s.spot.at), '${i + 1}') : c.drawCircle(at(s.spot.at), 1.5, Paint()..color = _ink);
      }
    }
    c.restore();
    if (numbers) {
      final t = _text(credit, 2.2, soft: true);
      t.paint(c, Offset(box.right - t.width, box.bottom + 1));
    }
  }

  void _dot(Canvas c, Offset at, String text) {
    c
      ..drawCircle(at, 3.9, Paint()..color = _paper)
      ..drawCircle(at, 3.4, Paint()..color = _ink);
    final t = _text(text, 3.8, heavy: true, colour: _paper);
    t.paint(c, at - Offset(t.width / 2, t.height / 2));
  }

  TextPainter _text(
    String s,
    double size, {
    bool heavy = false,
    bool soft = false,
    double wide = _in,
    int lines = 2,
    Color? colour,
  }) => TextPainter(
    text: TextSpan(
      text: s,
      style: (heavy ? YfType.headline : YfType.strong).copyWith(
        fontSize: size,
        height: 1.2,
        letterSpacing: 0,
        color: colour ?? (soft ? _ink.withValues(alpha: 0.68) : _ink),
      ),
    ),
    maxLines: lines,
    ellipsis: '…',
    textDirection: Words.rightToLeft ? TextDirection.rtl : TextDirection.ltr,
  )..layout(maxWidth: wide);
}
