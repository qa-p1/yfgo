import 'package:flutter/painting.dart';

import 'package:yf_kit/yf_kit.dart';

import '../style.dart' show hex;
import 'look.dart';

/// A look out of three colours: land, water and roads. All others are made from them so that words stay easy to read.
Look lookOf({required Color land, required Color water, required Color road}) {
  final dark = land.computeLuminance() < 0.22;
  final far = dark ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
  Color step(Color c, double t) => Color.lerp(c, far, t)!;
  // Words go as far from the land as they must.
  Color readable(Color from, Color on, double want) {
    var c = from;
    for (var t = 0.0; yfContrast(c, on) < want && t <= 1; t += 0.1) {
      c = Color.lerp(from, on.computeLuminance() < 0.18 ? const Color(0xFFFFFFFF) : const Color(0xFF000000), t)!;
    }
    return c;
  }

  final leaf = Color.lerp(land, dark ? const Color(0xFF2F6B3C) : const Color(0xFF8CCB86), 0.42)!;
  return Look(
    name: 'Own',
    land: hex(land),
    green: hex(leaf),
    water: hex(water),
    build: hex(step(land, dark ? 0.07 : 0.05)),
    road: hex(road),
    edge: hex(step(land, dark ? 0.03 : 0.12)),
    big: hex(Color.lerp(road, water, 0.22)!),
    bigEdge: hex(step(land, dark ? 0.16 : 0.24)),
    path: hex(step(land, 0.32)),
    rail: hex(step(land, 0.26)),
    text: hex(readable(step(land, 0.75), land, 7)),
    halo: hex(land),
    park: hex(readable(leaf, land, 4.5)),
    waterText: hex(readable(water, water, 4.5)),
    top: hex(step(land, dark ? 0.12 : 0.02)),
    dark: dark,
  );
}

Color colourOf(String hex) => Color(0xFF000000 | int.parse(hex.substring(1), radix: 16));

/// The three colours of a picture that make a map: what most of it is, what stands apart from that, and the lightest or the
/// darkest for the roads. [pixels] are red, green, blue and how solid.
({Color land, Color water, Color road}) coloursIn(List<int> pixels) {
  // Boxes of similar colours: 5 bits would tell apart what looks the same.
  final boxes = <int, List<double>>{};
  for (var i = 0; i + 3 < pixels.length; i += 4) {
    if (pixels[i + 3] < 128) continue;
    final r = pixels[i], g = pixels[i + 1], b = pixels[i + 2];
    final x = boxes.putIfAbsent((r >> 5) << 6 | (g >> 5) << 3 | b >> 5, () => [0, 0, 0, 0]);
    x[0] += r;
    x[1] += g;
    x[2] += b;
    x[3]++;
  }
  final l = boxes.values.toList()..sort((a, b) => b[3].compareTo(a[3]));
  if (l.isEmpty)
    return (land: colourOf(Look.calm.land), water: colourOf(Look.calm.water), road: colourOf(Look.calm.road));
  Color of(List<double> x) => Color.fromARGB(255, (x[0] / x[3]).round(), (x[1] / x[3]).round(), (x[2] / x[3]).round());
  double apart(Color a, Color b) => (a.r - b.r).abs() + (a.g - b.g).abs() + (a.b - b.b).abs();
  final most = of(l.first), all = l.fold(0.0, (n, x) => n + x[3]);
  // The land is behind everything, so it is quiet: far lighter or far darker than in the picture.
  final dark = most.computeLuminance() < 0.18;
  final land = Color.lerp(most, dark ? const Color(0xFF101216) : const Color(0xFFFFFFFF), dark ? 0.45 : 0.62)!;
  final some = [
    for (final x in l)
      if (x[3] / all > 0.012) of(x),
  ];
  Color pick(double Function(Color) worth) => some.isEmpty ? most : some.reduce((a, b) => worth(a) >= worth(b) ? a : b);
  final water = pick((c) => HSVColor.fromColor(c).saturation * 0.8 + apart(c, land) * 0.6 + (c.b - c.r) * 0.4);
  final light = pick((c) => dark ? c.computeLuminance() : c.computeLuminance() + 0.2);
  final road = dark ? Color.lerp(land, light, 0.45)! : Color.lerp(light, const Color(0xFFFFFFFF), 0.7)!;
  return (land: land, water: water, road: road);
}

/// Between two looks: 0 is the first. For a picture that follows the light of the day.
Look mixed(Look a, Look b, double t) {
  String m(String x, String y) => hex(Color.lerp(colourOf(x), colourOf(y), t.clamp(0, 1))!);
  return Look(
    name: t < 0.5 ? a.name : b.name,
    land: m(a.land, b.land),
    green: m(a.green, b.green),
    water: m(a.water, b.water),
    build: m(a.build, b.build),
    road: m(a.road, b.road),
    edge: m(a.edge, b.edge),
    big: m(a.big, b.big),
    bigEdge: m(a.bigEdge, b.bigEdge),
    path: m(a.path, b.path),
    rail: m(a.rail, b.rail),
    text: m(a.text, b.text),
    halo: m(a.halo, b.halo),
    park: m(a.park, b.park),
    waterText: m(a.waterText, b.waterText),
    top: m(a.top, b.top),
    dark: t < 0.5 ? a.dark : b.dark,
  );
}

/// Black or white, whichever is easier to read on a colour.
Color readableOn(Color c) => yfContrast(c, const Color(0xFF000000)) > yfContrast(c, const Color(0xFFFFFFFF))
    ? const Color(0xFF000000)
    : const Color(0xFFFFFFFF);
