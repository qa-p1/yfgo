import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/errors.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/words/words.dart';

enum WarnKind { quake, storm, flood, fire, volcano, drought, other }

/// Something that the world warns of now.
class Warning {
  const Warning({
    required this.id,
    required this.kind,
    required this.title,
    required this.at,
    required this.when,
    this.level = 0,
    this.detail = '',
    this.link = '',
    this.size = 0,
    this.from = '',
  });
  final String id;
  final WarnKind kind;
  final String title, detail, link;
  final Point at;

  /// Unix seconds.
  final int when;

  /// 0 small, 1 worth to know, 2 severe.
  final int level;

  /// Of an earthquake.
  final double size;
  final String from;

  /// So far away it still matters to somebody.
  double get reaches => switch (kind) {
    WarnKind.quake => 60000.0 * math.pow(2, math.max(0, size - 4.5)),
    WarnKind.storm => 500000,
    WarnKind.flood || WarnKind.fire => 150000,
    WarnKind.volcano => 120000,
    _ => 200000,
  };

  bool near(Point p) => metresBetween(at, p) <= math.min(reaches, 1500000);

  IconData get icon => switch (kind) {
    WarnKind.quake => Ph.waveform,
    WarnKind.storm => Ph.hurricane,
    WarnKind.flood => Ph.waves,
    WarnKind.fire => Ph.fire,
    WarnKind.volcano => Ph.mountains,
    WarnKind.drought => Ph.sun,
    WarnKind.other => Ph.warning,
  };

  String get word => switch (kind) {
    WarnKind.quake => w('Earthquake'),
    WarnKind.storm => w('Storm'),
    WarnKind.flood => w('Flood'),
    WarnKind.fire => w('Fire'),
    WarnKind.volcano => w('Volcano'),
    WarnKind.drought => w('Drought'),
    WarnKind.other => w('Warning'),
  };
}

final quakesUri = Uri.https('earthquake.usgs.gov', '/earthquakes/feed/v1.0/summary/2.5_day.geojson');
final gdacsUri = Uri.https('www.gdacs.org', '/gdacsapi/api/events/geteventlist/EVENTS4APP');

List<Map<Object?, Object?>> _features(Object? json) => json is Map && json['features'] is List
    ? (json['features'] as List).whereType<Map<Object?, Object?>>().toList()
    : const [];

Point? _point(Map<Object?, Object?> f) {
  final g = f['geometry'];
  if (g is! Map || g['type'] != 'Point' || g['coordinates'] is! List) return null;
  final c = (g['coordinates'] as List).whereType<num>().toList();
  return c.length < 2 ? null : (c[0].toDouble(), c[1].toDouble());
}

List<Warning> readQuakes(Object? json) => [
  for (final f in _features(json))
    if ((_point(f), f['properties']) case (final Point at, final Map p))
      if (p['mag'] case final num mag)
        Warning(
          id: 'q${f['id']}',
          kind: WarnKind.quake,
          title: '${p['place'] ?? ''}',
          at: at,
          when: ((p['time'] as num?) ?? 0) ~/ 1000,
          level: mag >= 6
              ? 2
              : mag >= 4.5
              ? 1
              : 0,
          size: mag.toDouble(),
          link: '${p['url'] ?? ''}',
          from: 'USGS',
        ),
];

List<Warning> readGdacs(Object? json) => [
  for (final f in _features(json))
    if ((_point(f), f['properties']) case (final Point at, final Map p))
      if (p['eventtype'] != 'EQ' && '${p['iscurrent']}' != 'false')
        Warning(
          id: 'g${p['eventtype']}${p['eventid']}',
          kind: switch (p['eventtype']) {
            'TC' => WarnKind.storm,
            'FL' => WarnKind.flood,
            'WF' => WarnKind.fire,
            'VO' => WarnKind.volcano,
            'DR' => WarnKind.drought,
            _ => WarnKind.other,
          },
          title: '${p['name'] ?? p['description'] ?? ''}',
          detail: '${(p['severitydata'] as Map?)?['severitytext'] ?? ''}',
          at: at,
          when: (DateTime.tryParse('${p['datemodified'] ?? p['fromdate']}Z')?.millisecondsSinceEpoch ?? 0) ~/ 1000,
          level: switch ('${p['alertlevel']}'.toLowerCase()) {
            'red' => 2,
            'orange' => 1,
            _ => 0,
          },
          link: '${(p['url'] as Map?)?['report'] ?? ''}',
          from: 'GDACS',
        ),
];

/// Earthquakes of the last day, and the storms, floods, fires and volcanoes of now. One service that does not answer does not take
/// the other one away.
final warningsProvider = FutureProvider.autoDispose<List<Warning>>((ref) async {
  final net = ref.read(clientProvider);
  Object? bad;
  Future<List<Warning>> ask(Uri u, List<Warning> Function(Object?) read) async {
    try {
      final a = await net.get(u, why: Why.warning, keep: const Duration(minutes: 12));
      if (a.status != 200) throw AppFailure('net', w('The warnings cannot be had now.'));
      return read(a.json);
    } on Object catch (e) {
      bad = e;
      return const [];
    }
  }

  final l = (await Future.wait([ask(quakesUri, readQuakes), ask(gdacsUri, readGdacs)])).expand((x) => x).toList();
  if (l.isEmpty && bad != null) throw bad!;
  return l..sort((a, b) => a.level != b.level ? b.level.compareTo(a.level) : b.when.compareTo(a.when));
}, retry: (_, _) => null);

/// Whether something is worth a word at a place now.
List<Warning> nearOf(List<Warning> all, Point at) => [
  for (final x in all)
    if (x.level > 0 && x.near(at) && Clock.unix - x.when < 3 * 86400) x,
];
