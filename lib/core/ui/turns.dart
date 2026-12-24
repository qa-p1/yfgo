import 'package:flutter/widgets.dart';
import 'package:yf_kit/yf_kit.dart';

import '../bridge/api/route.dart';
import '../words/words.dart';

/// The sign of a turn.
IconData turnIcon(YfAct a) => switch (a) {
  YfAct.start || YfAct.straight => Ph.arrowUp,
  YfAct.slightLeft || YfAct.keepLeft || YfAct.exitLeft => Ph.arrowUpLeft,
  YfAct.slightRight || YfAct.keepRight || YfAct.exitRight => Ph.arrowUpRight,
  YfAct.left => Ph.arrowBendUpLeft,
  YfAct.right => Ph.arrowBendUpRight,
  YfAct.sharpLeft => Ph.arrowBendDownLeft,
  YfAct.sharpRight => Ph.arrowBendDownRight,
  YfAct.uTurn => Ph.arrowUUpLeft,
  YfAct.merge => Ph.arrowsMerge,
  YfAct.roundabout => Ph.arrowsClockwise,
  YfAct.ferry => Ph.boat,
  YfAct.stairsUp || YfAct.stairsDown => Ph.stairs,
  YfAct.stop => Ph.mapPin,
  YfAct.arrive => Ph.flagCheckered,
};

/// "Turn left", without the street.
String turnWords(YfStep s) => switch (s.act) {
  YfAct.start => w('Set off'),
  YfAct.straight => w('Go on'),
  YfAct.slightLeft => w('Bear left'),
  YfAct.left => w('Turn left'),
  YfAct.sharpLeft => w('Turn sharp left'),
  YfAct.slightRight => w('Bear right'),
  YfAct.right => w('Turn right'),
  YfAct.sharpRight => w('Turn sharp right'),
  YfAct.uTurn => w('Turn around'),
  YfAct.keepLeft => w('Keep left'),
  YfAct.keepRight => w('Keep right'),
  YfAct.exitLeft => w('Take the exit on the left'),
  YfAct.exitRight => w('Take the exit on the right'),
  YfAct.merge => w('Merge'),
  YfAct.roundabout => s.exit > 0 ? w('Roundabout, exit {n}', {'n': s.exit}) : w('Go through the roundabout'),
  YfAct.ferry => w('Take the ferry'),
  YfAct.stairsUp => w('Go up the stairs'),
  YfAct.stairsDown => w('Go down the stairs'),
  YfAct.stop => switch (s.side) {
    < 0 => w('Your stop, on the left'),
    > 0 => w('Your stop, on the right'),
    _ => w('Your stop'),
  },
  YfAct.arrive => switch (s.side) {
    < 0 => w('You are there, on the left'),
    > 0 => w('You are there, on the right'),
    _ => w('You are there'),
  },
};

/// The street after a turn: its name, else its number.
String streetOf(YfStep s) => s.name.isNotEmpty ? s.name : s.number;

/// "Turn left onto Janpath".
String stepWords(YfStep s) {
  final street = streetOf(s), turn = turnWords(s);
  if (street.isEmpty) return s.toward.isEmpty ? turn : w('{turn} toward {place}', {'turn': turn, 'place': s.toward});
  if (s.act == YfAct.start || s.act == YfAct.straight) return w('{turn} on {street}', {'turn': turn, 'street': street});
  if (s.act == YfAct.stop || s.act == YfAct.arrive) return turn;
  return w('{turn} onto {street}', {'turn': turn, 'street': street});
}
