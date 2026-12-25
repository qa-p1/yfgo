import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// Writes a PNG row by row into a file, on its own isolate, so a picture for a wall never lies in the memory as a whole.
class PngFile {
  PngFile._(this._file, this._isolate, this._to, this._from, this._answers);
  final File _file;
  final Isolate _isolate;
  final SendPort _to;
  final ReceivePort _from;
  final StreamIterator<Object?> _answers;

  static Future<PngFile> open(File file, int wide, int high) async {
    await file.parent.create(recursive: true);
    final from = ReceivePort();
    final isolate = await Isolate.spawn(_write, (from.sendPort, file.path, wide, high), onError: from.sendPort);
    final answers = StreamIterator<Object?>(from);
    await answers.moveNext();
    final first = answers.current;
    if (first is! SendPort) {
      from.close();
      throw FileSystemException('could not write', file.path);
    }
    return PngFile._(file, isolate, first, from, answers);
  }

  /// Some full rows: red, green, blue and how solid. Waits until they are written.
  Future<void> rows(Uint8List pixels) async {
    _to.send(TransferableTypedData.fromList([pixels]));
    await _said();
  }

  Future<File> done() async {
    _to.send(null);
    await _said();
    _from.close();
    return _file;
  }

  Future<void> _said() async {
    if (!await _answers.moveNext() || _answers.current != true)
      throw FileSystemException('could not write', _file.path);
  }

  Future<void> stop() async {
    _isolate.kill(priority: Isolate.immediate);
    _from.close();
    if (await _file.exists()) await _file.delete();
  }
}

final Uint32List _sums = () {
  final t = Uint32List(256);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = c & 1 == 1 ? 0xEDB88320 ^ c >> 1 : c >> 1;
    }
    t[n] = c;
  }
  return t;
}();

Future<void> _write((SendPort, String, int, int) ask) async {
  final (say, path, wide, high) = ask;
  final f = File(path).openSync(mode: FileMode.write);
  void part(String name, List<int> data) {
    final b = Uint8List(12 + data.length), v = ByteData.sublistView(b);
    v.setUint32(0, data.length);
    b
      ..setAll(4, name.codeUnits)
      ..setAll(8, data);
    var c = 0xFFFFFFFF;
    for (var i = 4; i < 8 + data.length; i++) {
      c = _sums[(c ^ b[i]) & 255] ^ c >> 8;
    }
    v.setUint32(8 + data.length, c ^ 0xFFFFFFFF);
    f.writeFromSync(b);
  }

  f.writeFromSync(const [137, 80, 78, 71, 13, 10, 26, 10]);
  final head = ByteData(13)
    ..setUint32(0, wide)
    ..setUint32(4, high)
    ..setUint8(8, 8)
    ..setUint8(9, 2);
  part('IHDR', head.buffer.asUint8List());
  // 300 dots for an inch, so that a printer knows how large it is.
  part(
    'pHYs',
    (ByteData(9)
          ..setUint32(0, 11811)
          ..setUint32(4, 11811)
          ..setUint8(8, 1))
        .buffer
        .asUint8List(),
  );
  final pack = ZLibEncoder(level: 5).startChunkedConversion(_Chunks((b) => part('IDAT', b)));
  final from = ReceivePort();
  say.send(from.sendPort);
  await for (final x in from) {
    if (x is! TransferableTypedData) break;
    final p = x.materialize().asUint8List(), rows = p.length ~/ 4 ~/ wide, raw = Uint8List(rows * (wide * 3 + 1));
    for (var y = 0, o = 0, i = 0; y < rows; y++) {
      // Each point as the difference to the one on its left: large areas of one colour become nothing.
      raw[o++] = 1;
      for (var n = 0; n < wide; n++, i += 4) {
        for (var k = 0; k < 3; k++) {
          raw[o++] = n == 0 ? p[i + k] : p[i + k] - p[i - 4 + k];
        }
      }
    }
    pack.add(raw);
    say.send(true);
  }
  pack.close();
  part('IEND', const []);
  f.closeSync();
  from.close();
  say.send(true);
}

class _Chunks implements Sink<List<int>> {
  _Chunks(this.on);
  final void Function(List<int>) on;
  @override
  void add(List<int> data) {
    if (data.isNotEmpty) on(data);
  }

  @override
  void close() {}
}
