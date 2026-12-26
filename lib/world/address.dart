import '../core/bridge/api/search.dart';
import '../core/point.dart';
import 'area_online.dart';
import 'buildings.dart';

/// Where a point is, in words, anywhere on earth. A saved map has its streets in the index. The places of the whole world have none,
/// so there the street and the house come from the piece of the map at that point, which is mostly on the screen already.
Future<YfAddress?> addressAt(AreaOnline areas, Point at) async {
  final index = await areas.best(at);
  return index == null ? null : addressOn(index, at);
}

/// The same with an index that is open already.
Future<YfAddress> addressOn(YfIndex index, Point at) async {
  final a = await index.at(lon: at.$1, lat: at.$2);
  if (a.street.isNotEmpty) return a;
  final piece = await pieceAt(at);
  return piece == null ? a : index.atOn(lon: at.$1, lat: at.$2, piece: piece);
}
