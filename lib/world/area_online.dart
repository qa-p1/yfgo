import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/search.dart';
import '../core/point.dart';

/// Search and streets around a point where no region is saved: small parts of our world files, loaded when they are needed.
final areaOnlineProvider = Provider<AreaOnline>((ref) => AreaOnline());

class AreaOnline {
  Future<YfIndex?> index(Point at) async => null;
}
