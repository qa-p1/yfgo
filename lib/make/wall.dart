import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/sky.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/words/words.dart';
import '../map/looks/look.dart';
import '../map/looks/own.dart';
import '../world/drawing.dart';

/// The wallpaper changes by itself while yfgo runs: `lon lat metres`, empty for off.
const wallSetting = Setting('make.wall', '');

/// The colours of the map at a moment: night, the short warm light at both ends of the day, and day.
Look lightAt(Point at, int when) {
  final h = yfSun(lon: at.$1, lat: at.$2, when: when).height;
  const dusk = Look.paper;
  if (h < -6) return Look.night;
  if (h < 4) return mixed(Look.night, dusk, (h + 6) / 10);
  if (h < 22) return mixed(dusk, Look.calm, (h - 4) / 18);
  return Look.calm;
}

/// Dots of the screen this runs on, upright on a phone.
Size screenDots() {
  final d = WidgetsBinding.instance.platformDispatcher.displays.firstOrNull?.size ?? const Size(1170, 2532);
  return Size(math.max(320, d.width), math.max(320, d.height));
}

/// Draws the wallpaper of now into a file.
Future<File> drawWall(Drawing d, Look look, Size dots) {
  final plan = Plan(wide: 100, high: 100 * dots.height / dots.width, look: look, framed: false);
  // Another name each time: some desktops do not look again at a file that they know.
  final f = File('${Folder.folder('out').path}/wall-${Clock.unix ~/ 60}.png');
  for (final old in Folder.folder('out').listSync().whereType<File>()) {
    if (old.uri.pathSegments.last.startsWith('wall-')) old.deleteSync();
  }
  return writePng(f, plan, d, scale: dots.width / 100);
}

/// Whether this device lets an app change its wallpaper. An iPhone does not.
bool get canHang => !Platform.isIOS;

const _native = MethodChannel('yfgo/system');

/// Puts a picture behind everything.
Future<void> hang(File f) async {
  Future<bool> run(String what, List<String> with_, [Map<String, String>? env]) async {
    try {
      return (await Process.run(what, with_, environment: env)).exitCode == 0;
    } on ProcessException {
      return false;
    }
  }

  var ok = false;
  if (Platform.isAndroid) {
    ok = await _native.invokeMethod<bool>('wallpaper', f.path) ?? false;
  } else if (Platform.isMacOS) {
    ok = await run('osascript', [
      '-e',
      'on run a',
      '-e',
      'tell application "System Events" to tell every desktop to set picture to item 1 of a',
      '-e',
      'end run',
      f.path, //
    ]);
  } else if (Platform.isWindows) {
    ok = await run(
      'powershell',
      [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r'''Add-Type 'using System.Runtime.InteropServices; public class W { [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int SystemParametersInfo(int a, int b, string c, int d); }'; if ([W]::SystemParametersInfo(20, 0, $env:YFGO_WALL, 3) -eq 0) { exit 1 }''',
      ],
      {'YFGO_WALL': f.path},
    );
  } else {
    ok = await run('plasma-apply-wallpaperimage', [f.path]);
    for (final key in const ['picture-uri', 'picture-uri-dark']) {
      ok = await run('gsettings', ['set', 'org.gnome.desktop.background', key, f.uri.toString()]) || ok;
    }
  }
  if (!ok) throw AppFailure('wall', w('This device did not take the picture. Save it and choose it in the settings.'));
}

/// Runs from the start of the app to its end.
final wallClockProvider = Provider<WallClock>((ref) {
  final clock = WallClock(ref);
  ref.onDispose(() => clock._timer?.cancel());
  ref.listen(setting(wallSetting), (_, _) => clock.look());
  return clock..look();
});

/// Changes the wallpaper every hour as long as yfgo runs.
class WallClock {
  WallClock(this._ref);
  final Ref _ref;
  Timer? _timer;
  Drawing? _d;
  String _of = '';

  void look() {
    _timer?.cancel();
    _timer = null;
    final s = _ref.read(settingsProvider.notifier).get(wallSetting);
    if (s.isEmpty || !canHang) return;
    unawaited(_do(s));
    _timer = Timer.periodic(const Duration(hours: 1), (_) => _do(s));
  }

  Future<void> _do(String s) async {
    final l = [for (final x in s.split(' ')) ?double.tryParse(x)];
    if (l.length != 3) return;
    try {
      final dots = screenDots(), at = (l[0], l[1]);
      if (_of != s) _d = null;
      final d = _d ??= await Drawing.bring(at, l[2], dots.width / dots.height);
      _of = s;
      await hang(await drawWall(d, lightAt(at, Clock.unix), dots));
    } on Object catch (e) {
      Log.warn('wall', e);
    }
  }
}
