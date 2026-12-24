import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/spot.dart';
import '../core/words/words.dart';
import 'icons.g.dart';
import 'looks/kind_colours.dart';

/// A kind of place: its sign, its colour and what it is called. From `assets/kinds.json`, which the core reads too.
class Kind {
  const Kind(this.id, this.iconName, this.group, this.reach, this.osm, this.words);
  final String id, iconName, group;

  /// How far people go for it, in metres.
  final double reach;
  final List<String> osm;
  final Map<String, Object?> words;

  IconData get icon => iconsByName[iconName] ?? PhFill.mapPin;
  Color get colour => kindColour(id, group);

  /// "Cafe", in the person's language.
  String get title {
    final l = (words[Words.language] ?? words['en']) as List?;
    final t = l == null || l.isEmpty ? id.replaceAll('_', ' ') : l.first as String;
    return t.isEmpty ? t : t.substring(0, 1).toUpperCase() + t.substring(1);
  }
}

/// What a place is called on the screen: its name, or what it is ("Toilets") when nobody gave it one.
String titleOf(Spot s) =>
    s.name.isEmpty && s.names.isEmpty && s.kind != 'place' && s.kind != 'house' ? Kinds.of(s.kind).title : s.title;

abstract final class Kinds {
  static List<Kind> all = const [];
  static Map<String, Kind> _byId = const {};
  static const _none = Kind('place', 'mapPin', 'noise', 1500, [], {
    'en': ['place'],
  });

  static Future<void> open() async => read(await rootBundle.loadString('assets/kinds.json'));
  static void read(String json) {
    all = [
      for (final k in (jsonDecode(json) as Map)['kinds'] as List)
        Kind(
          k['id'] as String,
          k['icon'] as String,
          k['group'] as String,
          (k['reach'] as num).toDouble(),
          (k['osm'] as List).cast<String>(),
          (k['words'] as Map).cast<String, Object?>(),
        ),
    ];
    _byId = {for (final k in all) k.id: k};
  }

  static Kind of(String id) => _byId[id] ?? _none;

  /// The kind for a value of OpenStreetMap, such as `fast_food`, or null.
  static Kind? ofOsm(String value) => _byId[value] ?? all.where((k) => k.osm.contains(value)).firstOrNull;
}
