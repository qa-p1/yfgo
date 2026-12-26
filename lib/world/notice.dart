import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/awake.dart';
import '../core/log.dart';
import '../core/running.dart';
import '../core/words/words.dart';
import 'download.dart';

/// While a map that the person asked for is loading, Android shows a notice with how far it is, and leaves yfgo running when another
/// app is in front. An iPhone stops an app a moment after it goes away. So there the screen stays on until the map is there, and who
/// looks at another app for half a minute does not stop it (`Breath` in ios/Runner/Opened.swift). After that the download rests, and goes
/// on when yfgo is open again, or at night.
final noticeProvider = Provider<Notice>((ref) {
  final n = Notice(ref, iPhone: Platform.isIOS);
  ref.onDispose(n.close);
  return n;
});

class Notice {
  Notice(this._ref, {this.iPhone = false}) {
    _ref.listen(downloadsProvider, (_, l) => _heard(l));
  }
  final Ref _ref;
  final bool iPhone;
  static const _native = MethodChannel('yfgo/system');
  bool _on = false;
  String _said = '';

  void _heard(List<Loading> l) {
    final now = l.where((l) => l.stage == LoadStage.runs && !l.wish.auto).firstOrNull;
    if (_on != (now != null)) {
      _on = now != null;
      if (iPhone) {
        Awake.keep(this, on: _on);
        _native
            .invokeMethod<void>('loads', _on)
            .catchError((Object e) => Log.say('notice', '${e.runtimeType}'))
            .ignore();
      }
    }
    final text = now == null ? '' : '${now.wish.name}, ${(now.share * 100).round()}%';
    if (text == _said) return;
    _said = text;
    (now == null ? Running.off(this) : Running.on(this, title: w('Saving maps'), text: text, loading: true)).ignore();
  }

  void close() {
    if (iPhone) Awake.keep(this, on: false);
    Running.off(this).ignore();
  }
}
