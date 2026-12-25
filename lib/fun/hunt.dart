import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/point.dart';
import '../core/settings.dart';

/// A clue: where it is, and the riddle that leads there.
@immutable
class Clue {
  const Clue(this.at, this.riddle);
  final Point at;
  final String riddle;
}

/// A treasure hunt. It goes as a code, with nobody in between.
@immutable
class Hunt {
  const Hunt({this.name = '', this.clues = const [], this.prize = '', this.found = 0});

  factory Hunt.fromJson(Map<String, Object?> j) => Hunt(
    name: '${j['n'] ?? ''}',
    prize: '${j['p'] ?? ''}',
    found: (j['f'] as num?)?.toInt() ?? 0,
    clues: [
      for (final c in (j['c'] as List?)?.take(40) ?? const <Object?>[])
        if (c is List && c.length == 3 && c[0] is num && c[1] is num)
          Clue(((c[0] as num) / 1e5, (c[1] as num) / 1e5), '${c[2]}'),
    ],
  );
  Map<String, Object?> toJson() => {
    'n': name,
    if (prize.isNotEmpty) 'p': prize,
    if (found > 0) 'f': found,
    'c': [
      for (final c in clues) [(c.at.$1 * 1e5).round(), (c.at.$2 * 1e5).round(), c.riddle],
    ],
  };

  final String name, prize;
  final List<Clue> clues;

  /// How many are found.
  final int found;
  bool get done => clues.isNotEmpty && found >= clues.length;

  Hunt copy({String? name, List<Clue>? clues, String? prize, int? found}) =>
      Hunt(name: name ?? this.name, clues: clues ?? this.clues, prize: prize ?? this.prize, found: found ?? this.found);

  /// Packed, so that nobody reads the places by accident. It is a game, not a secret.
  String get link =>
      'yfgo://hunt#${base64Url.encode(zlib.encode(utf8.encode(jsonEncode(copy(found: 0).toJson())))).replaceAll('=', '')}';

  static Hunt? read(String text) {
    final m = RegExp(r'yfgo://hunt/?#([A-Za-z0-9_-]{8,6000})').firstMatch(text);
    if (m == null) return null;
    try {
      final b = zlib.decode(base64Url.decode(base64Url.normalize(m[1]!)));
      final h = Hunt.fromJson((jsonDecode(utf8.decode(b)) as Map).cast<String, Object?>());
      return h.clues.isEmpty || h.clues.any((c) => c.at.$1.abs() > 180 || c.at.$2.abs() > 90) ? null : h;
    } on Object {
      return null;
    }
  }
}

/// How near counts as found: places of phones are not better than this.
const huntNear = 22.0;

const _made = Setting<Map<String, Object?>>('fun.hunt.made', {}),
    _played = Setting<Map<String, Object?>>('fun.hunt.played', {});
final madeHunt = Provider<Hunt>((ref) => Hunt.fromJson(ref.watch(setting(_made))));
final playedHunt = Provider<Hunt>((ref) => Hunt.fromJson(ref.watch(setting(_played))));
void keepMade(WidgetRef ref, Hunt h) => ref.read(settingsProvider.notifier).put(_made, h.toJson());
void keepPlayed(WidgetRef ref, Hunt h) => ref.read(settingsProvider.notifier).put(_played, h.toJson());
