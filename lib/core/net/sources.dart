import 'dart:convert';

import 'package:flutter/services.dart';

/// Somebody whose data yfgo uses: `assets/sources.json`, the same as `docs/sources.md` says.
class Source {
  const Source({
    required this.name,
    this.hosts = const [],
    this.what = '',
    this.licence = '',
    this.link = '',
    this.credit = '',
    this.gap = Duration.zero,
    this.atOnce = 6,
    this.offline = false,
  });

  factory Source.fromJson(Map<String, Object?> j) => Source(
    name: j['name']! as String,
    hosts: (j['hosts'] as List? ?? const []).cast<String>(),
    what: j['what'] as String? ?? '',
    licence: j['licence'] as String? ?? '',
    link: j['link'] as String? ?? '',
    credit: j['credit'] as String? ?? '',
    gap: Duration(milliseconds: j['gap'] as int? ?? 0),
    atOnce: j['atOnce'] as int? ?? 6,
    offline: j['inFiles'] == true,
  );

  final String name, what, licence, link, credit;
  final List<String> hosts;

  /// The least time between two questions, and how many may run together.
  final Duration gap;
  final int atOnce;

  /// It is in the files of a region, and not asked while the app runs.
  final bool offline;
}

abstract final class Sources {
  static List<Source> all = const [];
  static const _other = Source(name: '', gap: Duration(milliseconds: 100), atOnce: 4);

  static Future<void> open() async => read(await rootBundle.loadString('assets/sources.json'));
  static void read(String json) =>
      all = [for (final s in jsonDecode(json) as List) Source.fromJson((s as Map).cast<String, Object?>())];

  static Source of(String host) => all.firstWhere(
    (s) => s.hosts.any((h) => host == h || (h.startsWith('*.') && host.endsWith(h.substring(1)))),
    orElse: () => _other,
  );
}
