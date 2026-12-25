import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/fixes.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/words/words.dart';

/// Notes of OpenStreetMap: words at a point that somebody who knows the map there reads and puts right. They need no login.
/// Tests of a person go to the test server: `YFGO_OSM=master.apis.dev.openstreetmap.org`.
final notesProvider = Provider<Notes>((ref) => Notes(ref));

class Notes {
  Notes(this._ref);
  final Ref _ref;
  static final host = Platform.environment['YFGO_OSM'] ?? 'api.openstreetmap.org';

  /// Where everybody sees it.
  static String page(int id) => 'https://www.openstreetmap.org/note/$id';

  /// The editor of openstreetmap.org right at the place, where a person with a login changes the map themselves.
  static String editor(Point at) =>
      'https://www.openstreetmap.org/edit?editor=id#map=19/${at.$2.toStringAsFixed(6)}/${at.$1.toStringAsFixed(6)}';

  Future<int> _send(Point at, String text) async {
    final a = await _ref
        .read(clientProvider)
        .send(
          'POST',
          Uri.https(host, '/api/0.6/notes.json', {
            'lat': at.$2.toStringAsFixed(6),
            'lon': at.$1.toStringAsFixed(6),
            'text': text,
          }),
          why: Why.fix,
        );
    final about = a.status == 200 && a.json is Map ? (a.json! as Map)['properties'] : null;
    final id = about is Map ? about['id'] : null;
    if (id is! num) {
      throw AppFailure('osm-note', w('OpenStreetMap did not take it now. yfgo keeps it and tries again.'));
    }
    return id.toInt();
  }

  bool _busy = false;

  /// Sends what waits, one after the other. What does not go now stays and goes later.
  Future<AppFailure?> sendWaiting() async {
    if (_busy) return null;
    _busy = true;
    try {
      for (final f in _ref.read(fixesProvider).where((f) => f.waits).toList().reversed) {
        final id = await _send(f.spot.at, f.text);
        await _ref.read(fixes).change(f, {'note': id});
      }
      return null;
    } on Object catch (e) {
      Log.say('fix', e.runtimeType.toString());
      return AppFailure.of(e);
    } finally {
      _busy = false;
    }
  }

  /// Sends one right now. Null when it went out.
  Future<AppFailure?> send(Fix f) async {
    try {
      final id = await _send(f.spot.at, f.text);
      await _ref.read(fixes).change(f, {'note': id});
      return null;
    } on Object catch (e) {
      Log.say('fix', e.runtimeType.toString());
      return AppFailure.of(e);
    }
  }

  /// Asks which of the last ones somebody has put right.
  Future<void> look() async {
    for (final f in _ref.read(fixesProvider).where((f) => f.note != null && !f.solved).take(10).toList()) {
      try {
        final a = await _ref
            .read(clientProvider)
            .get(Uri.https(host, '/api/0.6/notes/${f.note}.json'), why: Why.fix, keep: const Duration(hours: 1));
        final p = a.status == 200 && a.json is Map ? (a.json! as Map)['properties'] : null;
        if (p is Map && p['status'] == 'closed') await _ref.read(fixes).change(f, {'solved': true});
      } on Object catch (e) {
        Log.say('fix', e.runtimeType.toString());
        return;
      }
    }
  }
}

/// What a mapper needs, in English, because people of all countries read it: what is there, and the facts as the map writes them.
String noteText(String what, {Map<String, String> tags = const {}, String words = '', bool there = false}) => [
  what,
  for (final MapEntry(:key, :value) in tags.entries)
    if (key != 'lon' && key != 'lat') '$key=$value',
  if (words.trim().isNotEmpty) words.trim(),
  if (there) 'Seen on the spot.',
  'Sent with yfgo',
].join('\n');
