import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

/// The four colours of "Colours and icon". Black and white, as in yfvp, is what everybody sees at first, so the map is the only
/// colour there is. The other three change only the accent. The values are those of `docs/design.md`.
(YfPalette light, YfPalette dark) coloursOf(String name) => switch (name) {
  'Coral' => (_coralLight, _coralDark),
  'Leaf' => (_leafLight, _leafDark),
  'Lime' => (_limeLight, _limeDark),
  _ => (yfgoLight, yfgoDark),
};

const colourNames = ['Black and white', 'Coral', 'Leaf', 'Lime'];

const yfgoLight = YfPalette(
  brightness: Brightness.light,
  bg: Color(0xFFECEDEE),
  surface: Color(0xFFFFFFFF),
  raised: Color(0xFFF6F6F7),
  ink: Color(0xFF121416),
  inkSoft: Color(0xFF55595E),
  inkFaint: Color(0xFF8F9499),
  line: Color(0xFFD9DCDF),
  accent: Color(0xFF16181B),
  onAccent: Color(0xFFFFFFFF),
  accentSoft: Color(0xFFE2E5E8),
  accentText: Color(0xFF16181B),
  warn: Color(0xFF9A4600),
  warnSoft: Color(0xFFFFE7CE),
);
const yfgoDark = YfPalette(
  brightness: Brightness.dark,
  bg: Color(0xFF0B0C0D),
  surface: Color(0xFF17191B),
  raised: Color(0xFF232629),
  ink: Color(0xFFF2F4F6),
  inkSoft: Color(0xFFA8AEB4),
  inkFaint: Color(0xFF6A7076),
  line: Color(0xFF30343A),
  accent: Color(0xFFF2F4F6),
  onAccent: Color(0xFF121416),
  accentSoft: Color(0xFF33383D),
  accentText: Color(0xFFF2F4F6),
  warn: Color(0xFFFFB36B),
  warnSoft: Color(0xFF472A12),
);

const _coralLight = YfPalette(
  brightness: Brightness.light,
  bg: Color(0xFFECEDEE),
  surface: Color(0xFFFFFFFF),
  raised: Color(0xFFF6F6F7),
  ink: Color(0xFF121416),
  inkSoft: Color(0xFF55595E),
  inkFaint: Color(0xFF8F9499),
  line: Color(0xFFD9DCDF),
  accent: Color(0xFFD93A22),
  onAccent: Color(0xFFFFFFFF),
  accentSoft: Color(0xFFFFE3DD),
  accentText: Color(0xFFAC2A15),
  warn: Color(0xFF9A4600),
  warnSoft: Color(0xFFFFE7CE),
);
const _coralDark = YfPalette(
  brightness: Brightness.dark,
  bg: Color(0xFF0B0C0D),
  surface: Color(0xFF17191B),
  raised: Color(0xFF232629),
  ink: Color(0xFFF2F4F6),
  inkSoft: Color(0xFFA8AEB4),
  inkFaint: Color(0xFF6A7076),
  line: Color(0xFF30343A),
  accent: Color(0xFFFF7F69),
  onAccent: Color(0xFF3B0C03),
  accentSoft: Color(0xFF54201A),
  accentText: Color(0xFFFFB9AC),
  warn: Color(0xFFFFB36B),
  warnSoft: Color(0xFF472A12),
);

const _leafLight = YfPalette(
  brightness: Brightness.light,
  bg: Color(0xFFECEDEE),
  surface: Color(0xFFFFFFFF),
  raised: Color(0xFFF6F6F7),
  ink: Color(0xFF121416),
  inkSoft: Color(0xFF55595E),
  inkFaint: Color(0xFF8F9499),
  line: Color(0xFFD9DCDF),
  accent: Color(0xFF0C7A4B),
  onAccent: Color(0xFFFFFFFF),
  accentSoft: Color(0xFFD3F1E0),
  accentText: Color(0xFF075C37),
  warn: Color(0xFF9A4600),
  warnSoft: Color(0xFFFFE7CE),
);
const _leafDark = YfPalette(
  brightness: Brightness.dark,
  bg: Color(0xFF0B0C0D),
  surface: Color(0xFF17191B),
  raised: Color(0xFF232629),
  ink: Color(0xFFF2F4F6),
  inkSoft: Color(0xFFA8AEB4),
  inkFaint: Color(0xFF6A7076),
  line: Color(0xFF30343A),
  accent: Color(0xFF5DD69A),
  onAccent: Color(0xFF00301A),
  accentSoft: Color(0xFF134331),
  accentText: Color(0xFFA5ECC8),
  warn: Color(0xFFFFB36B),
  warnSoft: Color(0xFF472A12),
);

const _limeLight = YfPalette(
  brightness: Brightness.light,
  bg: Color(0xFFECEDEE),
  surface: Color(0xFFFFFFFF),
  raised: Color(0xFFF6F6F7),
  ink: Color(0xFF121416),
  inkSoft: Color(0xFF55595E),
  inkFaint: Color(0xFF8F9499),
  line: Color(0xFFD9DCDF),
  accent: Color(0xFF1A2410),
  onAccent: Color(0xFFD8FA62),
  accentSoft: Color(0xFFE3F6A5),
  accentText: Color(0xFF40540A),
  warn: Color(0xFF9A4600),
  warnSoft: Color(0xFFFFE7CE),
);
const _limeDark = YfPalette(
  brightness: Brightness.dark,
  bg: Color(0xFF0B0C0D),
  surface: Color(0xFF17191B),
  raised: Color(0xFF232629),
  ink: Color(0xFFF2F4F6),
  inkSoft: Color(0xFFA8AEB4),
  inkFaint: Color(0xFF6A7076),
  line: Color(0xFF30343A),
  accent: Color(0xFFCFF24F),
  onAccent: Color(0xFF1C2700),
  accentSoft: Color(0xFF36451A),
  accentText: Color(0xFFDDF58F),
  warn: Color(0xFFFFB36B),
  warnSoft: Color(0xFF472A12),
);

/// The theme of the kit. A switch that is on is white in the dark look, so its knob has to be dark there.
ThemeData lookOf(YfPalette p) {
  final t = yfTheme(p);
  return t.copyWith(
    switchTheme: t.switchTheme.copyWith(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.onAccent : codePaper),
    ),
  );
}

/// A code is black on white in every look, or no gate can read it.
const codePaper = Color(0xFFFFFFFF), codeInk = Color(0xFF000000);
