import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show ExternalLibrary;

import 'bridge/api/about.dart';
import 'bridge/api/stop.dart';
import 'bridge/frb_generated.dart';
import 'errors.dart';

export 'bridge/api/stop.dart' show YfStop, YfError, YfRange;

/// Starts the core once. Tests give the library they built.
abstract final class Core {
  static bool _open = false;

  static Future<void> open({String? library}) async {
    if (_open) return;
    _open = true;
    final own = library ?? Platform.environment['YFGO_CORE'];
    await RustLib.init(externalLibrary: own == null ? null : ExternalLibrary.open(own));
  }

  static String get version => coreVersion();
}

/// Runs one question at a time of a kind: a newer one stops the one before. `await ways((stop) => roads.ways(…, stop: stop))`
/// throws an [AppFailure] with `stopped` when a newer one came.
class Latest {
  YfStop? _now;

  Future<T> call<T>(Future<T> Function(YfStop stop) run) async {
    _now?.stop();
    final mine = _now = YfStop();
    try {
      final r = await run(mine);
      if (_now != mine) throw AppFailure.of(const YfError(code: 'stopped', text: ''));
      return r;
    } on AppFailure {
      rethrow;
    } on Object catch (e) {
      throw AppFailure.of(e);
    } finally {
      if (_now == mine) _now = null;
    }
  }

  void stop() {
    _now?.stop();
    _now = null;
  }
}
