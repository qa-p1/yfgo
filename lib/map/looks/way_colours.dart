import 'dart:ui';

import '../../core/bridge/api/route.dart';

/// The colours along a way, the same in all looks: they are read as a scale and not as decoration.
const mainRoad = Color(0xFFE4573D),
    wideStreet = Color(0xFFF2A93B),
    smallStreet = Color(0xFF5BAE6A),
    pathColour = Color(0xFF2A8F8A);

/// Easy, some, hard, push.
const hardColours = [Color(0xFF3E9B4F), Color(0xFFF2C53B), Color(0xFFE8792E), Color(0xFFC2322B)];

/// Limits and warnings look like the signs beside the road.
const signRed = Color(0xFFD42B2B),
    signYellow = Color(0xFFFFC93C),
    signText = Color(0xFF20180A),
    signWhite = Color(0xFFFFFFFF);

/// How streets are shown in the bar of a way: main road, wide street, small street, path.
int streetClass(YfStreetKind k) => switch (k) {
  YfStreetKind.motorway || YfStreetKind.trunk || YfStreetKind.primary => 0,
  YfStreetKind.secondary || YfStreetKind.tertiary => 1,
  YfStreetKind.road || YfStreetKind.residential || YfStreetKind.living || YfStreetKind.service => 2,
  _ => 3,
};
const streetColours = [mainRoad, wideStreet, smallStreet, pathColour];

/// A colour from red, green and blue in one number, as timetables have them.
Color solid(int rgb) => Color(0xFF000000 | rgb);

/// The pane under the windscreen must not shine by itself.
const mirrorBlack = Color(0xFF000000);
