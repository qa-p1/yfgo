import 'package:flutter/painting.dart';

const _own = <String, int>{
  'cafe': 0xFFA0643C, 'tea': 0xFFA0643C, 'bar': 0xFFB0467A, 'alcohol': 0xFFB0467A, 'nightclub': 0xFFB0467A, //
  'pharmacy': 0xFF2FA36B,
  'police': 0xFF4A5FB5,
  'fire_station': 0xFFC24A3A,
  'toilets': 0xFF4B7BB8,
  'water': 0xFF2C93CF, //
  'metro': 0xFF2F6FED, 'metro_gate': 0xFF2F6FED, 'train': 0xFF2F6FED, 'tram': 0xFF2F6FED, 'bus_stop': 0xFF3D86C6, //
  'bus_station': 0xFF3D86C6, 'airport': 0xFF4D79C7, 'ferry': 0xFF2C93CF, 'fuel': 0xFF7A6AC2, 'charging': 0xFF1F9E75, //
  'bicycle': 0xFF2E9E63, 'bicycle_parking': 0xFF2E9E63, 'bicycle_rental': 0xFF2E9E63, 'post_office': 0xFFC24A3A, //
  'post_box': 0xFFC24A3A, 'museum': 0xFF9C6A3A, 'gallery': 0xFF9C6A3A, 'theatre': 0xFF9C6A3A, 'cinema': 0xFF9C6A3A, //
  'hairdresser': 0xFFA85FA0, 'beauty': 0xFFA85FA0, 'supermarket': 0xFFC75C87, 'convenience': 0xFFC75C87, //
  'market': 0xFFC75C87, 'mall': 0xFFC75C87, 'beach': 0xFFC2831F, 'lake': 0xFF2C93CF, 'spring': 0xFF2C93CF, //
  'waterfall': 0xFF2C93CF, 'peak': 0xFF7D6A58, 'cave': 0xFF7D6A58,
};

const _groups = <String, int>{
  'food': 0xFFE0662B, 'shop': 0xFFB96A93, 'fun': 0xFF9C6A3A, 'health': 0xFFDB4545, 'money': 0xFF3F8F5B, //
  'help': 0xFF4A5FB5, 'body': 0xFF3C7FA0, 'move': 0xFF4D79C7, 'public': 0xFF5F7FA8, 'sight': 0xFFC2831F, //
  'park': 0xFF3E9B4F, 'nature': 0xFF3E9B4F, 'faith': 0xFFA9792B, 'stay': 0xFF8763B8, 'area': 0xFF5E6B7C, //
};

Color kindColour(String id, String group) => Color(_own[id] ?? _groups[group] ?? 0xFF7D8790);

/// The same colour, readable as text on a light or a dark map.
Color kindText(Color c, {required bool dark}) {
  final had = _texts[(c, dark)];
  if (had != null) return had;
  var h = HSLColor.fromColor(c);
  h = dark
      ? h.withLightness(h.lightness < 0.74 ? 0.74 : h.lightness)
      : h.withLightness(h.lightness > 0.36 ? 0.36 : h.lightness);
  // Green and yellow are lighter to the eye than blue of the same lightness.
  while (!dark && h.lightness > 0.04 && 1.05 / (h.toColor().computeLuminance() + 0.05) < 5.2) {
    h = h.withLightness(h.lightness - 0.02);
  }
  return _texts[(c, dark)] = h.toColor();
}

final Map<(Color, bool), Color> _texts = {};

/// The white edge of a sign.
const signEdge = Color(0xFFFFFFFF);

/// The soft dark under a sign, and the ink of a plane.
const signShadow = Color(0x330F1928);
const signInk = Color(0xFF151B23);

/// `#RRGGBB` of a look, for things that Flutter draws.
Color colourOf(String hex) => Color(0xFF000000 | int.parse(hex.substring(1, 7), radix: 16));
