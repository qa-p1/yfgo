import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Where yfgo keeps everything. `YFGO_DIR` puts it elsewhere, so two copies can run on one computer.
abstract final class Folder {
  static Directory? _root;

  static Directory get root => _root ?? (throw StateError('Folder.open comes first'));
  static set root(Directory d) => _root = d..createSync(recursive: true);

  static Future<void> open() async {
    if (_root != null) return;
    final own = Platform.environment['YFGO_DIR'];
    root = own != null && own.isNotEmpty ? Directory(own) : await getApplicationSupportDirectory();
  }

  static File file(String name) => File('${root.path}/$name');
  static Directory folder(String name) => Directory('${root.path}/$name')..createSync(recursive: true);

  /// Writes the whole file or nothing, also when the app ends in the middle.
  static Future<void> write(File to, List<int> bytes) async {
    await to.parent.create(recursive: true);
    final part = File('${to.path}.new');
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(to.path);
  }
}
