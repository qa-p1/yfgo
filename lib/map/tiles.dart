import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre/maplibre.dart' as ml;

import '../core/log.dart';

/// Gives pieces of a kind of map. The part of the app that has them registers itself: `world` gives `map` and `heights`,
/// a layer gives its own.
typedef Pieces = Future<PieceAnswer> Function(int z, int x, int y, Future<void> cancelled);

sealed class PieceAnswer {
  const PieceAnswer();
}

class Piece extends PieceAnswer {
  const Piece(this.bytes);
  final Uint8List bytes;
}

/// There is nothing there, and that is sure.
class NoPiece extends PieceAnswer {
  const NoPiece();
}

/// It could not be had now. The map asks again later.
class LaterPiece extends PieceAnswer {
  const LaterPiece();
}

/// All that the map engine loads comes through here: `yfgo://<kind>/<z>/<x>/<y>`. The engine itself never opens a connection.
abstract final class MapTiles {
  static final Map<String, Pieces> _by = {};

  static void give(String kind, Pieces pieces) => _by[kind] = pieces;
  static void stop(String kind) => _by.remove(kind);

  /// One piece for somebody else than the map engine: buildings for their shade, streets for a name.
  static Future<PieceAnswer> ask(String kind, int z, int x, int y) async =>
      await _by[kind]?.call(z, x, y, Completer<void>().future) ?? const NoPiece();

  /// Counts what the engine asked for that is not ours. Must stay 0: a test looks.
  static int strange = 0;

  /// Nobody can give the map of what is looked at: no saved area, and no way to load it. The screen says so.
  static final ValueNotifier<bool> missing = ValueNotifier(false);
  static int _late = 0;
  static void _count(PieceAnswer a) {
    _late = a is LaterPiece ? _late + 1 : 0;
    missing.value = _late >= 4;
  }

  static void install() {
    ml.MapLibreNetwork.resourceProvider = ml.ResourceProvider(
      routes: const [
        ml.ResourceRoute(urlPrefix: 'yfgo://'),
        ml.ResourceRoute(urlPrefix: 'http'),
      ],
      callback: _answer,
    );
  }

  static Future<ml.ResourceResponse> _answer(ml.ResourceRequest r) async {
    final u = Uri.parse(r.url);
    if (u.scheme != 'yfgo') {
      strange++;
      Log.say('map', 'refused ${u.host}');
      return const ml.ResourceResponse.notFound();
    }
    final give = _by[u.host], p = u.pathSegments;
    if (u.host == 'letters') return _letters(p.last);
    if (give == null || p.length != 3) return const ml.ResourceResponse.noContent();
    try {
      final a = await give(int.parse(p[0]), int.parse(p[1]), int.parse(p[2].split('.').first), r.cancelled);
      if (u.host == 'map') _count(a);
      return switch (a) {
        Piece(:final bytes) => ml.ResourceResponse.bytes(bytes),
        NoPiece() => const ml.ResourceResponse.noContent(),
        LaterPiece() => const ml.ResourceResponse.error('later'),
      };
    } on Object catch (e) {
      Log.warn('map', e);
      return const ml.ResourceResponse.error('later');
    }
  }

  /// Our own letters, made by `tool/letters.py`. Other scripts come from `mapFonts`.
  static Future<ml.ResourceResponse> _letters(String range) async {
    try {
      return ml.ResourceResponse.bytes(Uint8List.sublistView(await rootBundle.load('assets/letters/$range')));
    } on Object {
      return const ml.ResourceResponse.noContent();
    }
  }
}

/// Goes up by one when pieces that failed can be asked again: a region was saved, or the connection is back.
final piecesProvider = NotifierProvider<PiecesNew, int>(PiecesNew.new);

class PiecesNew extends Notifier<int> {
  @override
  int build() => 0;
  void again() => state++;
}
