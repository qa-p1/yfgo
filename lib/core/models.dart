import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';

import 'errors.dart';
import 'folder.dart';
import 'net/client.dart';
import 'words/words.dart';

/// A model that is loaded only when somebody wants what it does: for listening, or a natural voice. One packed file
/// (`.tar.bz2`) from somewhere, of which only [wants] stay on the device.
class Model {
  const Model({required this.id, required this.from, required this.bytes, required this.wants});
  final String id;
  final Uri from;

  /// How much has to be loaded.
  final int bytes;

  /// The ends of the names of files that are kept, or of folders with a `/` at the end.
  final List<String> wants;

  Directory get folder => Directory('${Folder.root.path}/models/$id');
  bool get here => File('${folder.path}/ready').existsSync();

  /// The file whose name ends so.
  String file(String end) =>
      folder.listSync(recursive: true).map((f) => f.path).firstWhere((p) => p.endsWith(end), orElse: () => '');

  Future<void> remove() async => folder.existsSync() ? folder.delete(recursive: true).then((_) {}) : null;

  static const _step = 4 << 20;

  /// Loads and unpacks it, and says how far it is, 0 to 1. Goes on where it was stopped. Cancel the subscription to pause.
  /// It waits for [calm] between two parts.
  Stream<double> load(YfClient client, {Future<void> Function()? calm}) async* {
    if (here) {
      yield 1;
      return;
    }
    folder.createSync(recursive: true);
    final part = File('${folder.path}/pack.part');
    var at = part.existsSync() ? part.lengthSync() : 0, size = bytes;
    final out = await part.open(mode: FileMode.append);
    try {
      while (at < size) {
        await calm?.call();
        final a = await client.get(
          from,
          why: Why.model,
          range: Range(at, at + _step - 1),
          limit: const Duration(minutes: 3),
        );
        if (a.status == 416) break;
        if (a.status != 206) throw AppFailure('net', w('The model could not be loaded. Try again later.'));
        size = int.tryParse((a.headers['content-range'] ?? '').split('/').last) ?? size;
        if (a.bytes.isEmpty) break;
        await out.writeFrom(a.bytes);
        at += a.bytes.length;
        yield (at / size * 0.95).clamp(0, 0.95).toDouble();
      }
    } finally {
      await out.close();
    }
    final to = folder.path, wanted = wants;
    try {
      await Isolate.run(() => _unpack('$to/pack.part', to, wanted));
    } on Object {
      if (part.existsSync()) await part.delete();
      throw AppFailure('broken', w('The model was damaged on the way. Load it again.'));
    }
    await part.delete();
    await File('$to/ready').writeAsString('1');
    yield 1;
  }

  static void _unpack(String from, String to, List<String> wants) {
    final tar = '$to/pack.tar';
    final i = InputFileStream(from), o = OutputFileStream(tar);
    BZip2Decoder().decodeStream(i, o);
    i.closeSync();
    o.closeSync();
    final input = InputFileStream(tar);
    var found = 0;
    for (final f in TarDecoder().decodeStream(input)) {
      final name = f.name.replaceAll(r'\', '/');
      // Names in a file from elsewhere never become paths out of the folder.
      if (!f.isFile || name.split('/').contains('..')) continue;
      final short = name.contains('/') ? name.substring(name.indexOf('/') + 1) : name;
      if (!wants.any((e) => e.endsWith('/') ? short.startsWith(e) : short.endsWith(e))) continue;
      final out = OutputFileStream('$to/$short');
      f.writeContent(out);
      out.closeSync();
      found++;
    }
    input.closeSync();
    File(tar).deleteSync();
    if (found < wants.length) throw const FormatException('files are missing');
  }
}
