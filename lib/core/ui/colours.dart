import 'package:flutter/widgets.dart';
import 'package:yf_kit/yf_kit.dart';

/// The four colours of "Colours and icon". Sky is what everybody sees at first. The other three change only the accent.
/// The values are those of `docs/design.md`.
(YfPalette light, YfPalette dark) coloursOf(String name) => switch (name) {
  'Coral' => (_coralLight, _coralDark),
  'Leaf' => (_leafLight, _leafDark),
  'Lime' => (_limeLight, _limeDark),
  _ => (YfBrand.yfgo.light, YfBrand.yfgo.dark),
};

const colourNames = ['Sky', 'Coral', 'Leaf', 'Lime'];

const _coralLight = YfPalette(
  brightness: Brightness.light,
  bg: Color(0xFFEFF1F4),
  surface: Color(0xFFFFFFFF),
  raised: Color(0xFFF2F4F7),
  ink: Color(0xFF151B23),
  inkSoft: Color(0xFF58636F),
  inkFaint: Color(0xFF9AA5B1),
  line: Color(0xFFDFE4E9),
  accent: Color(0xFFD93A22),
  onAccent: Color(0xFFFFFFFF),
  accentSoft: Color(0xFFFFE3DD),
  accentText: Color(0xFFAC2A15),
  warn: Color(0xFF94490A),
  warnSoft: Color(0xFFFFEBD2),
);
const _coralDark = YfPalette(
  brightness: Brightness.dark,
  bg: Color(0xFF12161C),
  surface: Color(0xFF1C222B),
  raised: Color(0xFF29313C),
  ink: Color(0xFFEDF1F6),
  inkSoft: Color(0xFFA9B4C1),
  inkFaint: Color(0xFF616D7B),
  line: Color(0xFF38424F),
  accent: Color(0xFFFF7F69),
  onAccent: Color(0xFF3B0C03),
  accentSoft: Color(0xFF54201A),
  accentText: Color(0xFFFFB9AC),
  warn: Color(0xFFFFB770),
  warnSoft: Color(0xFF452C13),
);

const _leafLight = YfPalette(
  brightness: Brightness.light,
  bg: Color(0xFFEFF1F4),
  surface: Color(0xFFFFFFFF),
  raised: Color(0xFFF2F4F7),
  ink: Color(0xFF151B23),
  inkSoft: Color(0xFF58636F),
  inkFaint: Color(0xFF9AA5B1),
  line: Color(0xFFDFE4E9),
  accent: Color(0xFF0C7A4B),
  onAccent: Color(0xFFFFFFFF),
  accentSoft: Color(0xFFD3F1E0),
  accentText: Color(0xFF075C37),
  warn: Color(0xFF94490A),
  warnSoft: Color(0xFFFFEBD2),
);
const _leafDark = YfPalette(
  brightness: Brightness.dark,
  bg: Color(0xFF12161C),
  surface: Color(0xFF1C222B),
  raised: Color(0xFF29313C),
  ink: Color(0xFFEDF1F6),
  inkSoft: Color(0xFFA9B4C1),
  inkFaint: Color(0xFF616D7B),
  line: Color(0xFF38424F),
  accent: Color(0xFF5DD69A),
  onAccent: Color(0xFF00301A),
  accentSoft: Color(0xFF134331),
  accentText: Color(0xFFA5ECC8),
  warn: Color(0xFFFFB770),
  warnSoft: Color(0xFF452C13),
);

const _limeLight = YfPalette(
  brightness: Brightness.light,
  bg: Color(0xFFEFF1F4),
  surface: Color(0xFFFFFFFF),
  raised: Color(0xFFF2F4F7),
  ink: Color(0xFF151B23),
  inkSoft: Color(0xFF58636F),
  inkFaint: Color(0xFF9AA5B1),
  line: Color(0xFFDFE4E9),
  accent: Color(0xFF1A2410),
  onAccent: Color(0xFFD8FA62),
  accentSoft: Color(0xFFE3F6A5),
  accentText: Color(0xFF40540A),
  warn: Color(0xFF94490A),
  warnSoft: Color(0xFFFFEBD2),
);
const _limeDark = YfPalette(
  brightness: Brightness.dark,
  bg: Color(0xFF12161C),
  surface: Color(0xFF1C222B),
  raised: Color(0xFF29313C),
  ink: Color(0xFFEDF1F6),
  inkSoft: Color(0xFFA9B4C1),
  inkFaint: Color(0xFF616D7B),
  line: Color(0xFF38424F),
  accent: Color(0xFFCFF24F),
  onAccent: Color(0xFF1C2700),
  accentSoft: Color(0xFF36451A),
  accentText: Color(0xFFDDF58F),
  warn: Color(0xFFFFB770),
  warnSoft: Color(0xFF452C13),
);

/// A code is black on white in every look, or no gate can read it.
const codePaper = Color(0xFFFFFFFF), codeInk = Color(0xFF000000);
