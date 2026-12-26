import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/tiles.dart';
import '../core/errors.dart';
import '../core/log.dart';
import '../core/words/words.dart';
import '../map/style.dart' show latinReader;
import '../map/tiles.dart';
import 'online.dart';
import 'regions.dart';

/// Somebody who gives pieces of the map from far: OpenFreeMap and our own world files.
abstract class FarPieces {
  Future<PieceAnswer> piece(int z, int x, int y, Future<void> cancelled);
}

/// Null where the app must stay with what is saved, as in some tests.
final farPiecesProvider = Provider<FarPieces?>((ref) => ref.watch(onlinePiecesProvider));

/// Gives the map engine its pieces: from the regions, then from the kept ones, then from the internet.
final mapPiecesProvider = Provider<void>((ref) {
  final far = ref.watch(farPiecesProvider);
  // Who reads Latin letters gets a name in them for what nobody has written so.
  Future<PieceAnswer> read(PieceAnswer a, int z, int x, int y) async => a is Piece && latinReader(Words.language)
      ? Piece(await yfLatin(piece: a.bytes, language: Words.language, z: z, x: x, y: y))
      : a;
  MapTiles.give('map', (z, x, y, cancelled) async {
    // While the engine is made anew, because places of another town came, the one before still has the map.
    final Engine engine = ref.read(engineProvider).value ?? await ref.read(engineProvider.future);
    final own = await engine.tiles?.get_(z: z, x: x, y: y);
    if (own != null) return read(Piece(own), z, x, y);
    if (far == null) return const NoPiece();
    try {
      return await read(await far.piece(z, x, y, cancelled), z, x, y);
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (!e.stopped) Log.say('pieces', e.code);
      return const LaterPiece();
    }
  });
  ref.onDispose(() => MapTiles.stop('map'));
  // A region that was just saved is seen at once.
  ref.listen(engineProvider, (_, e) => e.hasValue ? ref.read(piecesProvider.notifier).again() : null);
});
