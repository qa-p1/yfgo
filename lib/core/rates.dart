import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'clock.dart';
import 'net/client.dart';
import 'errors.dart';

/// The exchange rates of a day: how much of each money one euro is.
class Rates {
  const Rates(this.euro, {this.day = ''});

  /// From Frankfurter: https://frankfurter.dev
  factory Rates.read(Object? json) {
    final j = json is Map ? json : const {};
    return Rates({
      'EUR': 1,
      for (final e in ((j['rates'] as Map?) ?? const {}).entries)
        if (e.value is num) '${e.key}': (e.value as num).toDouble(),
    }, day: '${j['date'] ?? ''}');
  }
  static const none = Rates({'EUR': 1});
  final Map<String, double> euro;

  /// `2026-12-24`, empty when nobody was asked yet.
  final String day;

  /// How much of [to] one [from] is. Null when the bank gives no rate for one of them.
  double? of(String from, String to) {
    if (from == to) return 1;
    final a = euro[from], b = euro[to];
    return a == null || b == null || a == 0 ? null : b / a;
  }
}

/// Asked once a day. Without a connection those of the last day are given, and before the first time there are none.
final ratesProvider = FutureProvider<Rates>((ref) async {
  try {
    final a = await ref
        .watch(clientProvider)
        .get(Uri.https('api.frankfurter.dev', '/v1/latest'), why: Why.money, keep: const Duration(hours: 20));
    return a.status == 200 ? Rates.read(jsonDecode(a.text)) : Rates.none;
  } on AppFailure {
    return Rates.none;
  }
});

/// Whether rates are older than a week, which is worth a word.
bool oldRates(Rates r) {
  final d = DateTime.tryParse('${r.day}T00:00:00Z');
  return d != null && Clock.now().difference(d).inDays > 7;
}
