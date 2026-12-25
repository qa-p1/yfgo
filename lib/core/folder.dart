import 'dart:async';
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
  static Future<void> write(File to, List<int> bytes) => _inRow(to, () => _write(to, bytes));

  /// Takes a file away, also one that is just being written: it does not come back.
  static Future<void> remove(File f) => _inRow(f, () async {
    if (await f.exists()) await f.delete();
  });

  // Two at once for one file would take the half-written one from each other. So one waits, and of those that wait only the
  // last is done: it is what the file has to be.
  static final Map<String, _Row> _rows = {};
  static Future<void> _inRow(File f, Future<void> Function() work) {
    final row = _rows[f.path];
    if (row == null) return _begin(f, work, _rows[f.path] = _Row());
    row.next = work;
    return (row.done ??= Completer()).future;
  }

  static Future<void> _begin(File f, Future<void> Function() work, _Row row) {
    void after(Object? _) {
      final next = row.next, done = row.done;
      if (next == null) {
        _rows.remove(f.path);
        return;
      }
      row
        ..next = null
        ..done = null;
      done!.complete(_begin(f, next, row));
    }

    return work()..then(after, onError: after);
  }

  static Future<void> _write(File to, List<int> bytes) async {
    await to.parent.create(recursive: true);
    final part = File('${to.path}.new');
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(to.path);
  }
}

/// What waits for one file.
class _Row {
  Future<void> Function()? next;
  Completer<void>? done;
}
