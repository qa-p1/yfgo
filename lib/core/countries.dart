import 'dart:convert';
import 'dart:io' show gzip;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What is good to know in a country, from `assets/countries.json.gz`, which `tool/countries.py` makes from Wikidata and Wikivoyage. What is not
/// there is not known.
class Country {
  const Country(
    this.code,
    this.page, {
    this.plugs = const [],
    this.volts = '',
    this.side = '',
    this.call = '',
    this.money = const [],
    this.help = const {},
    this.guide = const {},
  });

  factory Country.fromJson(String code, Map<String, Object?> j) => Country(
    code,
    j['page'] as String? ?? '',
    plugs: _list(j['plug']),
    volts: j['volt'] as String? ?? '',
    side: j['side'] as String? ?? '',
    call: j['call'] as String? ?? '',
    money: _list(j['money']),
    help: {for (final e in ((j['help'] as Map?) ?? const {}).entries) '${e.key}': _list(e.value)},
    guide: ((j['guide'] as Map?) ?? const {}).cast<String, String>(),
  );
  static List<String> _list(Object? l) => l is List ? l.whereType<String>().toList() : const [];

  /// Two letters: `IN`.
  final String code;

  /// Its page of Wikivoyage, which is its English name.
  final String page;

  /// The letters of its plugs: C, D, M.
  final List<String> plugs;
  final String volts;

  /// `left` or `right`: the side of the street one drives on.
  final String side;
  final String call;

  /// Three letters each.
  final List<String> money;

  /// `all`, `police`, `fire`, `doctor`, `mountain`, with their numbers.
  final Map<String, List<String>> help;

  /// English sentences of travellers: `tip`, `water`, `ways`, `holidays`, `plug`.
  final Map<String, String> guide;
}

final countriesProvider = FutureProvider<Map<String, Country>>((ref) async {
  final b = await rootBundle.load('assets/countries.json.gz');
  final j = jsonDecode(utf8.decode(gzip.decode(b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes)))) as Map;
  return {
    for (final e in j.entries) '${e.key}': Country.fromJson('${e.key}', (e.value as Map).cast<String, Object?>()),
  };
});
