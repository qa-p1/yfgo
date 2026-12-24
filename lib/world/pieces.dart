import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/log.dart';
import '../map/tiles.dart';
import 'online.dart';
import 'regions.dart';

/// Somebody who gives pieces of the map from far: our own world files, then OpenFreeMap. In the order they are tried.
abstract class FarPieces {
  Future<PieceAnswer> piece(int z, int x, int y, Future<void> cancelled);
}

/// Null where the app must stay with what is saved, as in some tests.
final farPiecesProvider = Provider<FarPieces?>((ref) => ref.watch(onlinePiecesProvider));

/// Gives the map engine its pieces: from the regions, then from the kept ones, then from the internet.
final mapPiecesProvider = Provider<void>((ref) {
  final far = ref.watch(farPiecesProvider);
  MapTiles.give('map', (z, x, y, cancelled) async {
    final engine = await ref.read(engineProvider.future);
    final own = await engine.tiles?.get_(z: z, x: x, y: y);
    if (own != null) return Piece(own);
    if (far == null) return const NoPiece();
    try {
      return await far.piece(z, x, y, cancelled);
    } on AppFailure catch (e) {
      if (!e.stopped) Log.say('pieces', e.code);
      return const LaterPiece();
    }
  });
  ref.onDispose(() => MapTiles.stop('map'));
  // A region that was just saved is seen at once.
  ref.listen(engineProvider, (_, e) => e.hasValue ? ref.read(piecesProvider.notifier).again() : null);
});
