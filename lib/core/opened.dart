import 'dart:io';

import 'package:flutter/services.dart';

import 'log.dart';

/// Something that another app or the system gave to yfgo: a file, or a text with a link or an address in it.
class Opened {
  const Opened({this.path = '', this.name = '', this.text = '', this.type = ''});
  final String path, name, text, type;
  bool get isPicture =>
      type.startsWith('image/') || RegExp(r'\.(jpe?g|png|heic|webp)$', caseSensitive: false).hasMatch(name);
  bool get isFile => path.isNotEmpty;

  /// Many files in one, such as all places of another map app.
  bool get isPacked => RegExp(r'\.(zip|osf)$', caseSensitive: false).hasMatch(name);

  /// Lines of words, such as a column of addresses out of a table.
  bool get isList => RegExp(r'\.(csv|tsv|txt)$', caseSensitive: false).hasMatch(name);

  /// What the program was started with, on a computer.
  static List<String> args = const [];

  static const _native = MethodChannel('yfgo/open');

  static void Function(Opened x)? _to;

  /// A file that was dropped on the window.
  static void give(Opened x) => _to?.call(x);

  /// Tells of each one, first of those that came before anybody listened.
  static Future<void> listen(void Function(Opened x) to) async {
    _to = to;
    for (final a in args) {
      final x = ofArgument(a);
      if (x != null) to(x);
    }
    args = const [];
    if (!Platform.isAndroid && !Platform.isIOS && !Platform.isMacOS) return;
    _native.setMethodCallHandler((c) async {
      if (c.method == 'open') to(_of(c.arguments as Map));
    });
    try {
      for (final x
          in await _native.invokeListMethod<Map<Object?, Object?>>('waiting') ?? const <Map<Object?, Object?>>[]) {
        to(_of(x));
      }
    } on Object catch (e) {
      Log.warn('open', e);
    }
  }

  static Opened _of(Map<Object?, Object?> m) => Opened(
    path: m['path'] as String? ?? '',
    name: m['name'] as String? ?? '',
    text: m['text'] as String? ?? '',
    type: m['type'] as String? ?? '',
  );

  /// A path, a `file:` address, or a link. Null for switches of the system such as `--profile`.
  static Opened? ofArgument(String a) {
    if (a.isEmpty || a.startsWith('-')) return null;
    final u = Uri.tryParse(a);
    final path = u != null && u.isScheme('file') ? u.toFilePath() : a;
    if (File(path).existsSync()) return Opened(path: path, name: path.split(RegExp(r'[/\\]')).last);
    // `C:\` is a letter of a disk and no scheme.
    return u != null && u.scheme.length > 1 ? Opened(text: a) : null;
  }
}
