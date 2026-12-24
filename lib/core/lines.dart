import 'point.dart';

/// A long line as a short text, for the database: the difference of each point to the one before, six places after the point.
/// The same form as the open "encoded polyline", with the latitude first.
String packLine(Iterable<Point> l) {
  final b = StringBuffer();
  var a = 0, o = 0;
  void put(int v) {
    var x = v < 0 ? ~(v << 1) : v << 1;
    while (x >= 32) {
      b.writeCharCode((32 | (x & 31)) + 63);
      x >>= 5;
    }
    b.writeCharCode(x + 63);
  }

  for (final p in l) {
    final y = (p.$2 * 1e6).round(), x = (p.$1 * 1e6).round();
    put(y - a);
    put(x - o);
    a = y;
    o = x;
  }
  return b.toString();
}

/// Reads [packLine], and lines of others with another number of places. What is damaged ends the line there.
List<Point> unpackLine(String s, {int places = 6}) {
  final out = <Point>[];
  var i = 0, a = 0, o = 0;
  var by = 1.0;
  for (var n = 0; n < places; n++) {
    by *= 10;
  }
  int? next() {
    var v = 0, shift = 0;
    while (i < s.length) {
      final c = s.codeUnitAt(i++) - 63;
      if (c < 0 || shift > 55) return null;
      v |= (c & 31) << shift;
      shift += 5;
      if (c < 32) return v.isOdd ? ~(v >> 1) : v >> 1;
    }
    return null;
  }

  while (i < s.length) {
    final y = next(), x = next();
    if (y == null || x == null) break;
    a += y;
    o += x;
    out.add((o / by, a / by));
  }
  return out;
}
