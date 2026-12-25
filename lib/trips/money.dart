import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/db/db.dart';
import '../core/rates.dart';
import 'trip.dart';

/// The person themselves among the people of a trip.
const me = 'me';

/// Somebody paid for some of the people. A row of `Table.trips` with `is: pay`: `what`, `amount`, `code`, `who`, `for` and `when`.
class Pay {
  const Pay({
    required this.id,
    required this.amount,
    required this.code,
    this.what = '',
    this.who = me,
    this.others = const [],
    this.when = 0,
  });
  factory Pay.of(Row r) => Pay(
    id: r.id,
    amount: (r['amount'] as num?)?.toDouble() ?? 0,
    code: r['code'] as String? ?? 'EUR',
    what: r['what'] as String? ?? '',
    who: r['who'] as String? ?? me,
    others: (r['for'] as List?)?.whereType<String>().toList() ?? const [],
    when: (r['when'] as num?)?.toInt() ?? 0,
  );
  final String id, code, what, who;
  final double amount;

  /// For whom it was, with whoever paid when they had a part. Empty: for all.
  final List<String> others;
  final int when;

  Map<String, Object?> toJson() => {
    'amount': amount,
    'code': code,
    'what': what,
    'who': who,
    if (others.isNotEmpty) 'for': others,
    'when': when,
  };
}

final tripPays = Provider.autoDispose.family<List<Pay>, String>(
  (ref, id) =>
      [for (final r in ref.watch(tripThings((id, 'pay')))) Pay.of(r)]..sort((a, b) => b.when.compareTo(a.when)),
);

/// Somebody has to give somebody an amount.
class Owes {
  const Owes(this.from, this.to, this.amount);
  final String from, to;
  final double amount;
}

/// What the payments of a trip come to.
class Settled {
  const Settled({this.sum = 0, this.balance = const {}, this.owes = const [], this.left = const {}});
  final double sum;

  /// Who is owed (more than 0) or owes (less).
  final Map<String, double> balance;

  /// The fewest payments that make everybody even.
  final List<Owes> owes;

  /// Sums in money that nobody gives a rate for. They are in nothing else here.
  final Map<String, double> left;
}

/// Splits everything in one money.
Settled settleUp(List<Pay> pays, List<String> people, String code, Rates rates) {
  final balance = {for (final x in people) x: 0.0}, left = <String, double>{};
  var sum = 0.0;
  for (final p in pays) {
    final r = rates.of(p.code, code);
    if (r == null) {
      left[p.code] = (left[p.code] ?? 0) + p.amount;
      continue;
    }
    final a = p.amount * r, to = p.others.isEmpty ? people : p.others;
    sum += a;
    balance[p.who] = (balance[p.who] ?? 0) + a;
    for (final x in to) {
      balance[x] = (balance[x] ?? 0) - a / to.length;
    }
  }
  // Whoever owes the most gives to whoever is owed the most, until all are even.
  final open = {...balance}, owes = <Owes>[];
  for (var i = 0; i < balance.length * 2; i++) {
    if (open.isEmpty) break;
    final low = open.entries.reduce((a, b) => b.value < a.value ? b : a);
    final high = open.entries.reduce((a, b) => b.value > a.value ? b : a);
    final a = math.min(-low.value, high.value);
    // Cents that come from dividing are nobody's debt.
    if (a < 0.01) break;
    owes.add(Owes(low.key, high.key, a));
    open[low.key] = low.value + a;
    open[high.key] = high.value - a;
  }
  return Settled(sum: sum, balance: balance, owes: owes, left: left);
}
