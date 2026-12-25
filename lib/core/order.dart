import 'point.dart';

/// A good order without streets, from straight lines: swaps and moves until none makes it shorter. The first place stays, and so
/// do all that are [fixed]. With [back] it ends where it began.
List<int> roughOrder(List<Point> l, List<bool> fixed, {bool back = false}) {
  final order = [for (var i = 0; i < l.length; i++) i];
  double far(int a, int b) => metresBetween(l[a], l[b]);
  double all(List<int> o) {
    var s = back ? far(o.last, o.first) : 0.0;
    for (var i = 1; i < o.length; i++) {
      s += far(o[i - 1], o[i]);
    }
    return s;
  }

  final free = [
    for (var i = 1; i < l.length; i++)
      if (!fixed[i]) i,
  ];
  var best = all(order), better = true;
  while (better) {
    better = false;
    for (final i in free) {
      for (final j in free) {
        if (i >= j) continue;
        // Swap two, or turn the part between them around when nothing in it is held.
        for (final turn in [false, true]) {
          if (turn && [for (var k = i; k <= j; k++) fixed[k]].contains(true)) continue;
          final o = [...order];
          if (turn) {
            o.setRange(i, j + 1, order.sublist(i, j + 1).reversed);
          } else {
            o[i] = order[j];
            o[j] = order[i];
          }
          final m = all(o);
          if (m < best - 1) {
            best = m;
            order.setAll(0, o);
            better = true;
          }
        }
      }
    }
  }
  return order;
}
