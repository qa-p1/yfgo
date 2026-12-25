import 'dart:async';
import 'dart:math' as math;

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

  /// The piece under the middle of the map that nobody could give: no saved area, and no way to load it. The screen says so.
  static final ValueNotifier<(int, int, int)?> missing = ValueNotifier(null);

  /// Where the map of the app looks.
  static (double, double) Function()? middle;

  static (int, int, int)? _have;
  static void _count(int z, int x, int y, PieceAnswer a) {
    final at = middle?.call();
    if (at == null || !holds((z, x, y), at)) return;
    if (a is! LaterPiece) {
      if (a is Piece) _have = (z, x, y);
      missing.value = null;
    } else if (_have == null || _have!.$1 < z || !holds(_have!, at)) {
      missing.value = (z, x, y);
    }
  }

  /// Whether a point lies in a piece.
  static bool holds((int, int, int) piece, (double, double) at) {
    final n = 1 << piece.$1, la = at.$2.clamp(-85.05, 85.05) * math.pi / 180;
    final x = ((at.$1 + 180) / 360 * n).floor() % n;
    final y = ((1 - math.log(math.tan(la) + 1 / math.cos(la)) / math.pi) / 2 * n).floor();
    return x == piece.$2 && y == piece.$3;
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
      final z = int.parse(p[0]), x = int.parse(p[1]), y = int.parse(p[2].split('.').first);
      final a = await answer(u.host, z, x, y, r.cancelled);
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

  /// Waits between two tries of a piece that could not be had, in seconds.
  static List<int> waits = const [1, 2, 3, 5, 8, 12, 20, 30];
  static Completer<void> _awake = Completer();

  /// The connection is better, or something was saved: what waits is tried again at once.
  static void wake() {
    final a = _awake;
    _awake = Completer();
    a.complete();
  }

  /// The engine never asks twice for a piece that failed: the hole would stay until the person looks elsewhere and comes back.
  /// So a piece that cannot be had now is tried again here, as long as it is on the screen.
  static Future<PieceAnswer> answer(String kind, int z, int x, int y, Future<void> cancelled) async {
    var gone = false;
    final left = cancelled.then((_) => gone = true);
    for (var i = 0; ; i++) {
      PieceAnswer a;
      try {
        a = await _by[kind]?.call(z, x, y, cancelled) ?? const NoPiece();
      } on Object catch (e) {
        Log.warn('map', e);
        a = const LaterPiece();
      }
      if (kind == 'map') _count(z, x, y, a);
      if (a is! LaterPiece || gone || i > 200) return a;
      final wait = Completer<void>(), t = Timer(Duration(seconds: waits[math.min(i, waits.length - 1)]), wait.complete);
      await Future.any([wait.future, _awake.future, left]);
      t.cancel();
      if (gone) return const LaterPiece();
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
  void again() {
    state++;
    MapTiles.wake();
  }
}
