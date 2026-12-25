import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:yf_kit/yf_kit.dart';

import 'log.dart';
import 'words/words.dart';

/// The light of the phone: a torch, and SOS in Morse.
abstract final class Light {
  static CameraController? _camera;
  static Timer? _blink;

  /// `off`, `on` or `sos`.
  static final ValueNotifier<String> now = ValueNotifier('off');
  static bool get can => Platform.isAndroid || Platform.isIOS;

  static Future<bool> _open() async {
    if (_camera != null) return true;
    try {
      final all = await availableCameras();
      final back = all.where((c) => c.lensDirection == CameraLensDirection.back).firstOrNull;
      if (back == null) return false;
      final c = CameraController(back, ResolutionPreset.low, enableAudio: false);
      await c.initialize();
      _camera = c;
      return true;
    } on Object catch (e) {
      Log.warn('light', e);
      return false;
    }
  }

  static Future<bool> on() async {
    _blink?.cancel();
    if (!await _open()) return false;
    now.value = 'on';
    await _shine(true);
    return true;
  }

  static Future<void> _shine(bool on) async {
    try {
      await _camera?.setFlashMode(on ? FlashMode.torch : FlashMode.off);
    } on Object catch (e) {
      Log.warn('light', e);
    }
  }

  /// Three short, three long, three short, again and again: when it is lit, in steps of 200 ms.
  static const sos = [
    1, 0, 1, 0, 1, 0, 0, 0, 1, 1, 1, 0, 1, 1, 1, 0, 1, 1, 1, 0, 0, 0, 1, 0, 1, 0, 1, 0, 0, 0, 0, 0, 0, 0, //
  ];

  static Future<bool> call() async {
    if (!await _open()) return false;
    now.value = 'sos';
    var i = 0;
    _blink?.cancel();
    _blink = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final n = i++ % sos.length, before = sos[(n - 1) % sos.length];
      if (sos[n] != before || i == 1) _shine(sos[n] == 1);
    });
    return true;
  }

  static Future<void> off() async {
    _blink?.cancel();
    _blink = null;
    now.value = 'off';
    final c = _camera;
    _camera = null;
    if (c == null) return;
    try {
      await c.setFlashMode(FlashMode.off);
      await c.dispose();
    } on Object catch (e) {
      Log.warn('light', e);
    }
  }
}

/// Switches the torch.
class LightRow extends StatelessWidget {
  const LightRow({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Light.now,
    builder: (context, now, _) => YfCard.rows([
      YfSwitchRow(
        icon: Ph.flashlight,
        title: w('Torch'),
        value: now == 'on',
        onChanged: (x) async {
          HapticFeedback.selectionClick();
          final fine = x ? await Light.on() : true;
          if (!x) await Light.off();
          if (!fine && context.mounted) showYfToast(context, w('The light cannot be used now.'));
        },
      ),
    ]),
  );
}
