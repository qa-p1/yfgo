import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/search.dart';
import '../core/bridge/api/view.dart';
import '../core/errors.dart';
import '../core/point.dart';
import '../core/words/words.dart';
import '../map/looks/look.dart';
import '../map/looks/own.dart';
import 'buildings.dart';
import 'png_file.dart';

/// The box around a point: [metres] wide, [aspect] is the width for a height of 1.
YfBounds boxAround(Point at, double metres, double aspect) {
  final e = metres / 2 / (111320 * math.cos(at.$2 * math.pi / 180)), n = metres / 2 / aspect / 111320;
  return YfBounds(west: at.$1 - e, south: at.$2 - n, east: at.$1 + e, north: at.$2 + n);
}

/// A part of the map as shapes. Points go from 0 to 1 over the width.
class Drawing {
  Drawing(this.box, this.metres, this._d)
    : paths = [for (final (i, g) in _d.groups.indexed) _path(g, closed: i == 0 || i == 1 || i == 3)];
  final YfBounds box;

  /// Width of the box.
  final double metres;
  final YfDrawing _d;

  /// Green, water, rivers, buildings, paths, rails, small, middle and big roads.
  final List<Path> paths;
  double get high => _d.high;
  bool get empty => _d.groups.every((g) => g.ends.isEmpty);
  List<YfDrawnGroup> get groups => _d.groups;

  /// The most important first.
  List<YfDrawnName> get names => _d.names;

  static Path _path(YfDrawnGroup g, {required bool closed}) {
    final p = Path(), l = Float32List.fromList(g.points);
    var from = 0;
    for (final end in g.ends) {
      // A copy of each part: the path keeps nothing of the list.
      p.addPolygon([for (var i = from; i < end; i++) Offset(l[i * 2], l[i * 2 + 1])], closed);
      from = end;
    }
    return p;
  }

  /// Where a place is in the picture, with 1 for the width.
  Offset at(Point p) {
    double y(double lat) => math.log(math.tan(math.pi / 4 + lat * math.pi / 360));
    final top = y(box.north), low = y(box.south);
    return Offset((p.$1 - box.west) / (box.east - box.west), (top - y(p.$2)) / (top - low) * high);
  }

  /// Loads what lies in the box. The pieces are the largest ones that still show every street of this size.
  static Future<Drawing> bring(Point at, double metres, double aspect) async {
    final b = boxAround(at, metres, aspect), box = (b.west, b.south, b.east, b.north);
    var z = 15;
    while (z > 9 && piecesIn(box, z, most: 400).length > 36) {
      z--;
    }
    final l = await bringPieces(piecesIn(box, z, most: 60), z);
    if (l.isEmpty) {
      throw AppFailure(
        'no-map',
        w('The map of this part could not be loaded. Try again with internet, or save the area.'),
      );
    }
    return Drawing(b, metres, await yfDrawing(pieces: l, bounds: b, off: 0.00025, languages: [Words.language]));
  }

  /// How wide each part is drawn, 1 for the width: as in the world, but never so thin that it is lost.
  late final widths = [
    for (final (real, least) in const [
      (0.0, 0.0),
      (0.0, 0.0),
      (5.0, 0.0011),
      (0.0, 0.0),
      (2.0, 0.00045),
      (3.0, 0.0008),
      (7.0, 0.0008),
      (12.0, 0.0017),
      (18.0, 0.0028),
    ])
      math.max(real / metres, least),
  ];

  List<String> colours(Look l) => [
    l.green,
    l.water,
    l.water,
    l.build,
    l.path,
    l.rail,
    l.road == l.land ? l.edge : l.road,
    l.road == l.land ? l.path : l.road,
    l.big, //
  ];

  /// Draws it with 1 for the width: scale the canvas before.
  void paint(Canvas c, Look look, {bool buildings = true, bool paths = true}) {
    c
      ..save()
      ..clipRect(Rect.fromLTWH(0, 0, 1, high))
      ..drawRect(Rect.fromLTWH(-0.1, -0.1, 1.2, high + 0.2), Paint()..color = colourOf(look.land));
    final l = colours(look);
    for (final (i, p) in this.paths.indexed) {
      if ((i == 3 && !buildings) || (i == 4 && !paths)) continue;
      final area = widths[i] == 0;
      // On light land white streets need an edge to be seen.
      if (!area && i >= 6 && !look.dark) {
        c.drawPath(p, _line(look.bigEdge, widths[i] * (i == 6 ? 1.5 : 1.35)));
      }
      c.drawPath(p, area ? (Paint()..color = colourOf(l[i])) : _line(l[i], widths[i]));
    }
    c.restore();
  }

  Paint _line(String colour, double wide) => Paint()
    ..color = colourOf(colour)
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = wide;
}

/// Words that somebody put on a map.
class Mark {
  const Mark(this.at, this.text);
  final Point at;
  final String text;
}

/// What is made: how large, which words, which colours.
class Plan {
  const Plan({
    required this.wide,
    required this.high,
    required this.look,
    this.title = '',
    this.under = '',
    this.marks = const [],
    this.buildings = true,
    this.framed = true,
    this.names = false,
    this.metres = 0,
  });

  /// Millimetres on paper.
  final double wide, high;
  final Look look;
  final String title, under;
  final List<Mark> marks;
  final bool buildings;

  /// With a border and a title. Without, the map goes to the edge.
  final bool framed;

  /// Names of towns and streets.
  final bool names;

  /// Metres over the width of the map. Not 0 for a sheet to find the way with: it gets a scale and the north.
  final double metres;
  bool get sheet => metres > 0;

  double get edge => sheet ? 8 : (framed ? wide * 0.055 : 0);

  /// The height under the map for the words.
  double get foot => sheet
      ? 24
      : !framed
      ? 0
      : (title.isEmpty && under.isEmpty ? edge + wide * 0.03 : wide * 0.24);
  double get mapWide => wide - 2 * edge;
  double get mapHigh => high - edge - foot;
  double get aspect => mapWide / mapHigh;
}

const credit = '© OpenStreetMap';

/// Draws the whole thing onto a canvas that is [scale] times a millimetre.
void paintPlan(Canvas c, Plan p, Drawing d, double scale, {bool words = true, bool map = true}) {
  c
    ..save()
    ..scale(scale);
  final ink = colourOf(p.look.text), paper = colourOf(p.look.land);
  if (map) {
    c
      ..drawRect(Rect.fromLTWH(0, 0, p.wide, p.high), Paint()..color = paper)
      ..save()
      ..translate(p.edge, p.edge)
      ..scale(p.mapWide);
    d.paint(c, p.look, buildings: p.buildings);
    c.restore();
  }
  if (words) {
    if (p.names) _paintNames(c, p, d);
    for (final m in p.marks) {
      final at = Offset(p.edge, p.edge) + d.at(m.at) * p.mapWide;
      if (!Rect.fromLTWH(p.edge, p.edge, p.mapWide, p.mapHigh).contains(at)) continue;
      final r = p.sheet ? 1.6 : p.wide * 0.011, tall = p.sheet ? 3.6 : p.wide * 0.036;
      c
        ..drawCircle(at, r * 1.35, Paint()..color = colourOf(p.look.halo))
        ..drawCircle(at, r, Paint()..color = ink);
      final right = at.dx < p.wide * 0.62;
      for (final halo in const [true, false]) {
        final t = _words(m.text, tall, ink, halo: halo ? colourOf(p.look.halo) : null, wide: p.wide * 0.4);
        t.paint(c, Offset(right ? at.dx + r * 2 : at.dx - r * 2 - t.width, at.dy - t.height / 2));
        t.dispose();
      }
    }
    if (p.sheet) {
      _paintFoot(c, p, ink);
    } else if (p.framed) {
      var y = p.high - p.foot + p.wide * 0.035;
      if (p.title.isNotEmpty) {
        final t = _words(p.title, p.wide * 0.092, ink, wide: p.mapWide, heavy: true, lines: 1);
        final fit = math.min(1.0, p.mapWide / math.max(t.width, 1));
        c
          ..save()
          ..translate(p.edge, y)
          ..scale(fit);
        t.paint(c, Offset.zero);
        c.restore();
        y += t.height * fit;
        t.dispose();
      }
      if (p.under.isNotEmpty) {
        final t = _words(p.under, p.wide * 0.03, ink.withValues(alpha: 0.7), wide: p.mapWide * 0.72, lines: 2);
        t.paint(c, Offset(p.edge, y + p.wide * 0.006));
        t.dispose();
      }
    }
    // The licence of the map asks for it, on every picture.
    final t = _words(credit, p.sheet ? 2.4 : p.wide * 0.014, ink.withValues(alpha: 0.6), wide: p.wide);
    t.paint(
      c,
      Offset(
        p.wide - t.width - (p.framed ? p.edge : p.wide * 0.02),
        p.high - t.height - (p.sheet ? 6 : (p.framed ? p.edge * 0.55 : p.wide * 0.02)),
      ),
    );
    t.dispose();
  }
  c.restore();
}

/// Names where there is room for them, the important ones first, none over another and none twice close by.
void _paintNames(Canvas c, Plan p, Drawing d) {
  final k = math.sqrt(p.wide / 210), ink = colourOf(p.look.text), halo = colourOf(p.look.halo);
  final taken = <(Offset, double)>[for (final m in p.marks) (Offset(p.edge, p.edge) + d.at(m.at) * p.mapWide, 5 * k)];
  final said = <String, List<Offset>>{};
  final frame = Rect.fromLTWH(p.edge, p.edge, p.mapWide, p.mapHigh);
  for (final n in d.names) {
    final place = n.rank < 3, size = const [5.2, 4.4, 3.5, 2.7, 2.3, 1.95][n.rank.clamp(0, 5)] * k;
    // A rough length saves laying out thousands of names that cannot fit.
    if (!place && n.text.length * size * 0.45 > n.room * p.mapWide) continue;
    final at = Offset(p.edge + n.x * p.mapWide, p.edge + n.y * p.mapWide);
    if (said[n.text]?.any((o) => (o - at).distance < 45 * k) ?? false) continue;
    final t = _words(n.text, size, ink, wide: place ? 34 * k : double.infinity, heavy: place, lines: 1);
    if (!place && t.width > n.room * p.mapWide * 1.05) {
      t.dispose();
      continue;
    }
    final r = t.height * 0.55,
        along = Offset(math.cos(n.turn), math.sin(n.turn)),
        half = math.max(0, t.width / 2 - r * 0.5);
    final own = [for (var x = -half; x <= half + 0.01; x += math.max(r, 0.5)) (at + along * x.toDouble(), r)];
    final free =
        own.every((o) => frame.deflate(r * 0.8).contains(o.$1)) &&
        own.every((o) => taken.every((x) => (x.$1 - o.$1).distance > x.$2 + o.$2));
    if (free) {
      taken.addAll(own);
      (said[n.text] ??= []).add(at);
      final h = _words(n.text, size, ink, halo: halo, wide: double.infinity, heavy: place, lines: 1);
      c
        ..save()
        ..translate(at.dx, at.dy)
        ..rotate(n.turn);
      for (final x in [h, t]) {
        x.paint(c, Offset(-t.width / 2, -t.height / 2));
      }
      c.restore();
      h.dispose();
    }
    t.dispose();
  }
}

/// A round number of metres that is at most [most]: 1, 2 or 5 and noughts.
double roundUnder(double most) {
  final p = math.pow(10, (math.log(most) / math.ln10).floor()).toDouble();
  return [5.0, 2.0, 1.0].map((x) => x * p).firstWhere((x) => x <= most, orElse: () => p);
}

/// Title, scale and north under a sheet.
void _paintFoot(Canvas c, Plan p, Color ink) {
  final top = p.high - p.foot + 3, line = Paint()..color = ink;
  if (p.title.isNotEmpty) {
    final t = _words(p.title, 6, ink, wide: p.mapWide * 0.5, lines: 1);
    t.paint(c, Offset(p.edge, top));
    t.dispose();
  }
  if (p.under.isNotEmpty) {
    final t = _words(p.under, 2.8, ink.withValues(alpha: 0.7), wide: p.mapWide * 0.5, lines: 2);
    t.paint(c, Offset(p.edge, top + 7.5));
    t.dispose();
  }
  // The arrow to the north, at the right end.
  final x = p.wide - p.edge - 4;
  c..drawPath(
    Path()
      ..moveTo(x, top)
      ..lineTo(x + 2.6, top + 7)
      ..lineTo(x, top + 5.4)
      ..lineTo(x - 2.6, top + 7)
      ..close(),
    line,
  );
  final n = _words(w('N'), 3.2, ink, wide: 20);
  n.paint(c, Offset(x - n.width / 2, top + 7.4));
  n.dispose();
  // The bar: at most a third of the width, in four parts.
  final per = p.metres / p.mapWide, long = roundUnder(per * p.mapWide * 0.3), mm = long / per, from = x - 12 - mm;
  for (var i = 0; i < 4; i++) {
    c.drawRect(
      Rect.fromLTWH(from + mm / 4 * i, top + 1.2, mm / 4, 1.5),
      i.isEven ? line : (Paint()..color = ink.withValues(alpha: 0.25)),
    );
  }
  final said = long >= 1000 ? '${(long / 1000).round()} km' : '${long.round()} m';
  for (final (text, at) in [('0', from), (said, from + mm)]) {
    final t = _words(text, 2.6, ink, wide: 40);
    t.paint(c, Offset(at - t.width / 2, top + 3.2));
    t.dispose();
  }
  final t = _words('1 : ${(per * 1000).round()}', 2.6, ink.withValues(alpha: 0.7), wide: 60);
  t.paint(c, Offset(from + mm / 2 - t.width / 2, top + 7.4));
  t.dispose();
}

TextPainter _words(
  String text,
  double size,
  Color colour, {
  Color? halo,
  required double wide,
  bool heavy = false,
  int lines = 2,
}) => TextPainter(
  text: TextSpan(
    text: text,
    style: (heavy ? YfType.headline : YfType.strong).copyWith(
      fontSize: size,
      height: 1.15,
      letterSpacing: 0,
      color: halo == null ? colour : null,
      foreground: halo == null
          ? null
          : (Paint()
              ..color = halo
              ..style = PaintingStyle.stroke
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = size * 0.28),
    ),
  ),
  maxLines: lines,
  ellipsis: heavy ? null : '…',
  textDirection: Words.rightToLeft ? TextDirection.rtl : TextDirection.ltr,
)..layout(maxWidth: heavy ? double.infinity : wide);

/// Dots for each millimetre at 300 for an inch.
const dots = 300 / 25.4;

/// Writes it as a PNG, a strip at a time, so that a wall is no more work for the memory than a postcard.
Future<File> writePng(File to, Plan p, Drawing d, {double scale = dots, void Function(double)? onPart}) async {
  final wide = (p.wide * scale).round(), high = (p.high * scale).round();
  final out = await PngFile.open(to, wide, high);
  try {
    // A graphics chip draws at most about 4000 dots at once, so the width goes in parts, too.
    const most = 2048;
    for (var y = 0; y < high; y += most ~/ 2) {
      final rows = math.min(most ~/ 2, high - y), strip = Uint8List(wide * rows * 4);
      for (var x = 0; x < wide; x += most) {
        final part = math.min(most, wide - x), rec = ui.PictureRecorder();
        final c = Canvas(rec, Rect.fromLTWH(0, 0, part.toDouble(), rows.toDouble()))
          ..translate(-x.toDouble(), -y.toDouble());
        paintPlan(c, p, d, scale);
        final drawn = rec.endRecording(), i = await drawn.toImage(part, rows);
        final b = (await i.toByteData())!;
        i.dispose();
        drawn.dispose();
        for (var r = 0; r < rows; r++) {
          strip.setRange(
            (r * wide + x) * 4,
            (r * wide + x + part) * 4,
            Uint8List.sublistView(b, r * part * 4, (r + 1) * part * 4),
          );
        }
      }
      await out.rows(strip);
      onPart?.call((y + rows) / high);
    }
    return await out.done();
  } on Object {
    await out.stop();
    rethrow;
  }
}

String _esc(String s) => const HtmlEscape().convert(s);

/// The shapes as text for a file, `M…L…` for a map that is [wide] units wide.
String _svgPath(YfDrawnGroup g, double wide, {required bool closed}) {
  final b = StringBuffer();
  var from = 0;
  for (final end in g.ends) {
    for (var i = from; i < end; i++) {
      b
        ..write(i == from ? 'M' : (i == from + 1 ? 'L' : ' '))
        ..write((g.points[i * 2] * wide).toStringAsFixed(1))
        ..write(' ')
        ..write((g.points[i * 2 + 1] * wide).toStringAsFixed(1));
    }
    if (closed) b.write('Z');
    from = end;
  }
  return b.toString();
}

/// The map alone as the inside of an SVG, [wide] units wide.
Future<String> svgMap(Drawing d, Look look, double wide, {bool buildings = true}) {
  final groups = d.groups,
      widths = d.widths,
      colours = d.colours(look),
      high = d.high,
      dark = look.dark,
      land = look.land,
      edge = look.bigEdge;
  return Isolate.run(() => _svgMap(groups, widths, colours, high, land, edge, dark, wide, buildings));
}

String _svgMap(
  List<YfDrawnGroup> groups,
  List<double> widths,
  List<String> colours,
  double high,
  String land,
  String edge,
  bool dark,
  double wide,
  bool buildings,
) {
  final b = StringBuffer('<rect width="$wide" height="${(high * wide).toStringAsFixed(1)}" fill="$land"/>');
  for (final (i, g) in groups.indexed) {
    if (g.ends.isEmpty || (i == 3 && !buildings)) continue;
    final area = widths[i] == 0, path = _svgPath(g, wide, closed: area);
    String line(String colour, double w) =>
        '<path d="$path" fill="none" stroke="$colour" stroke-width="${(w * wide).toStringAsFixed(2)}" stroke-linecap="round" stroke-linejoin="round"/>';
    if (area) {
      b.write('<path d="$path" fill="${colours[i]}"/>');
    } else {
      if (i >= 6 && !dark) b.write(line(edge, widths[i] * (i == 6 ? 1.5 : 1.35)));
      b.write(line(colours[i], widths[i]));
    }
  }
  return b.toString();
}

/// The whole poster as an SVG: sharp at any size.
Future<String> svgOf(Plan p, Drawing d) async {
  const u = 10.0; // ten units for a millimetre keep the file small and the lines exact
  final map = await svgMap(d, p.look, p.mapWide * u, buildings: p.buildings);
  final b = StringBuffer(
    '<svg xmlns="http://www.w3.org/2000/svg" width="${p.wide}mm" height="${p.high}mm" viewBox="0 0 ${p.wide * u} ${p.high * u}" '
    'font-family="Bricolage Grotesque, sans-serif">'
    '<rect width="100%" height="100%" fill="${p.look.land}"/>'
    '<svg x="${p.edge * u}" y="${p.edge * u}" width="${p.mapWide * u}" height="${p.mapHigh * u}">$map</svg>',
  );
  void text(
    String t,
    double x,
    double y,
    double size, {
    String anchor = 'start',
    int weight = 600,
    double o = 1,
  }) => b.write(
    '<text x="${(x * u).toStringAsFixed(1)}" y="${(y * u).toStringAsFixed(1)}" font-size="${(size * u).toStringAsFixed(1)}" '
    'font-weight="$weight" text-anchor="$anchor" fill="${p.look.text}" fill-opacity="$o">${_esc(t)}</text>',
  );
  for (final m in p.marks) {
    final at = Offset(p.edge, p.edge) + d.at(m.at) * p.mapWide, r = p.wide * 0.011;
    b.write(
      '<circle cx="${at.dx * u}" cy="${at.dy * u}" r="${r * u}" fill="${p.look.text}" stroke="${p.look.halo}" stroke-width="${r * u * 0.7}"/>',
    );
    text(m.text, at.dx + r * 2, at.dy + p.wide * 0.012, p.wide * 0.036);
  }
  if (p.framed) {
    final y = p.high - p.foot + p.wide * 0.035;
    if (p.title.isNotEmpty) text(p.title, p.edge, y + p.wide * 0.08, p.wide * 0.092, weight: 800);
    if (p.under.isNotEmpty) {
      text(p.under, p.edge, y + (p.title.isEmpty ? p.wide * 0.03 : p.wide * 0.14), p.wide * 0.03, o: 0.7);
    }
  }
  text(
    credit,
    p.wide - (p.framed ? p.edge : p.wide * 0.02),
    p.high - p.wide * 0.03,
    p.wide * 0.014,
    anchor: 'end',
    o: 0.6,
  );
  b.write('</svg>');
  return b.toString();
}

/// The poster as a PDF for a print shop: the map in lines, sharp at any size, and the words as a picture at 600 for an inch, so
/// that no shop needs the font.
Future<Uint8List> pdfOf(Plan p, Drawing d) async {
  // A part of the page with its words on clear ground.
  Future<(Rect, Uint8List, int, int)> words(Rect of, double scale) async {
    final wide = (of.width * scale).ceil(), high = (of.height * scale).ceil(), rec = ui.PictureRecorder();
    final c = Canvas(rec)..translate(-of.left * scale, -of.top * scale);
    paintPlan(c, p, d, scale, map: false);
    final drawn = rec.endRecording(), i = await drawn.toImage(wide, high);
    final b = Uint8List.sublistView((await i.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!);
    i.dispose();
    drawn.dispose();
    return (of, b, wide, high);
  }

  // At most 4000 dots wide, which is what every graphics chip can draw at once.
  final scale = math.min(600 / 25.4, 4000 / p.wide);
  // Names lie all over the sheet: strips of it, at 300 for an inch, so that a phone has the memory for it.
  final pictures = p.names
      ? [
          for (var y = 0.0; y < p.high; y += p.high / 6)
            await words(Rect.fromLTWH(0, y, p.wide, p.high / 6), math.min(dots, 4000 / p.wide)),
        ]
      : [
          await words(Rect.fromLTRB(0, p.framed ? p.high - p.foot : p.high * 0.95, p.wide, p.high), scale),
          for (final m in p.marks)
            if (d.at(m.at) * p.mapWide case final Offset o
                when o.dx > 0 && o.dx < p.mapWide && o.dy > 0 && o.dy < p.mapHigh)
              await words(
                Rect.fromCenter(
                  center: o + Offset(p.edge, p.edge),
                  width: p.wide * 0.9,
                  height: p.wide * 0.11,
                ).intersect(Rect.fromLTWH(0, 0, p.wide, p.high - p.foot)),
                scale,
              ),
        ];
  final groups = d.groups, widths = d.widths, colours = d.colours(p.look);
  final l = p.look;
  return _elsewhere((
    p.wide,
    p.high,
    p.edge,
    p.mapWide,
    p.mapHigh,
    l.land,
    l.bigEdge,
    l.dark,
    p.buildings,
    groups,
    widths,
    colours,
    pictures, //
  ));
}

typedef _PdfWork = (
  double,
  double,
  double,
  double,
  double,
  String,
  String,
  bool,
  bool,
  List<YfDrawnGroup>,
  List<double>,
  List<String>,
  List<(Rect, Uint8List, int, int)>,
);

/// Its own function, so that nothing of the page goes along to the other isolate.
Future<Uint8List> _elsewhere(_PdfWork x) => Isolate.run(() {
  final (wide, high, edge, mapWide, mapHigh, land, bigEdge, dark, buildings, groups, widths, colours, pictures) = x;
  return _pdf(wide, high, edge, mapWide, mapHigh, land, bigEdge, dark, buildings, groups, widths, colours, pictures);
});

Uint8List _pdf(
  double wide,
  double high,
  double edge,
  double mapWide,
  double mapHigh,
  String land,
  String bigEdge,
  bool dark,
  bool buildings,
  List<YfDrawnGroup> groups,
  List<double> widths,
  List<String> colours,
  List<(Rect, Uint8List, int, int)> pictures,
) {
  const mm = 72 / 25.4;
  String rgb(String h) => [
    for (final i in const [1, 3, 5]) (int.parse(h.substring(i, i + 2), radix: 16) / 255).toStringAsFixed(3),
  ].join(' ');
  final s = StringBuffer()
    ..writeln('$mm 0 0 ${-mm} 0 ${(high * mm).toStringAsFixed(3)} cm')
    ..writeln('${rgb(land)} rg 0 0 $wide $high re f')
    ..writeln('q $edge $edge $mapWide $mapHigh re W n 1 J 1 j');
  for (final (i, g) in groups.indexed) {
    if (g.ends.isEmpty || (i == 3 && !buildings)) continue;
    final area = widths[i] == 0, path = StringBuffer();
    var from = 0;
    for (final end in g.ends) {
      for (var k = from; k < end; k++) {
        path
          ..write((edge + g.points[k * 2] * mapWide).toStringAsFixed(3))
          ..write(' ')
          ..write((edge + g.points[k * 2 + 1] * mapWide).toStringAsFixed(3))
          ..write(k == from ? ' m ' : ' l ');
      }
      if (area) path.write('h ');
      from = end;
    }
    void line(String colour, double w) => s.writeln('${rgb(colour)} RG ${(w * mapWide).toStringAsFixed(3)} w $path S');
    if (area) {
      s.writeln('${rgb(colours[i])} rg $path f');
    } else {
      if (i >= 6 && !dark) line(bigEdge, widths[i] * (i == 6 ? 1.5 : 1.35));
      line(colours[i], widths[i]);
    }
  }
  s.writeln('Q');
  for (final (i, (r, _, _, _)) in pictures.indexed) {
    s.writeln('q ${r.width} 0 0 ${-r.height} ${r.left} ${r.bottom} cm /P$i Do Q');
  }
  final out = BytesBuilder(), at = <int>[];
  void put(String t) => out.add(latin1.encode(t));
  void object(String head, [List<int>? stream]) {
    at.add(out.length);
    put('${at.length} 0 obj\n');
    if (stream == null) {
      put('$head\nendobj\n');
    } else {
      put('<<$head /Filter /FlateDecode /Length ${stream.length}>>\nstream\n');
      out.add(stream);
      put('\nendstream\nendobj\n');
    }
  }

  put('%PDF-1.4\n%\xE2\xE3\xCF\xD3\n');
  object('<</Type /Catalog /Pages 2 0 R>>');
  object('<</Type /Pages /Kids [3 0 R] /Count 1>>');
  final names = [for (var i = 0; i < pictures.length; i++) '/P$i ${5 + i * 2} 0 R'].join(' ');
  object(
    '<</Type /Page /Parent 2 0 R /MediaBox [0 0 ${(wide * mm).toStringAsFixed(3)} ${(high * mm).toStringAsFixed(3)}] '
    '/Contents 4 0 R /Resources <</XObject <<$names>>>>>>',
  );
  object('', zlib.encode(latin1.encode(s.toString())));
  for (final (i, (_, b, w, h)) in pictures.indexed) {
    final plain = Uint8List(w * h * 3), solid = Uint8List(w * h);
    for (var n = 0; n < w * h; n++) {
      plain[n * 3] = b[n * 4];
      plain[n * 3 + 1] = b[n * 4 + 1];
      plain[n * 3 + 2] = b[n * 4 + 2];
      solid[n] = b[n * 4 + 3];
    }
    const kind = '/Type /XObject /Subtype /Image /BitsPerComponent 8';
    object('$kind /Width $w /Height $h /ColorSpace /DeviceRGB /SMask ${6 + i * 2} 0 R', zlib.encode(plain));
    object('$kind /Width $w /Height $h /ColorSpace /DeviceGray', zlib.encode(solid));
  }
  final list = out.length;
  put('xref\n0 ${at.length + 1}\n0000000000 65535 f \n');
  for (final x in at) {
    put('${x.toString().padLeft(10, '0')} 00000 n \n');
  }
  put('trailer\n<</Size ${at.length + 1} /Root 1 0 R>>\nstartxref\n$list\n%%EOF\n');
  return out.takeBytes();
}
