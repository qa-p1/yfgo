import 'dart:io';
import 'dart:typed_data';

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

/// A picture file of colours: red, green, blue and how solid, for each point, [wide] in a row.
Uint8List pngOf(Uint8List pixels, int wide) {
  final high = pixels.length ~/ 4 ~/ wide, raw = Uint8List((wide * 4 + 1) * high), out = BytesBuilder(copy: false);
  for (var y = 0; y < high; y++) {
    raw.setRange(y * (wide * 4 + 1) + 1, (y + 1) * (wide * 4 + 1), pixels, y * wide * 4);
  }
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
    out.add(b);
  }

  out.add(const [137, 80, 78, 71, 13, 10, 26, 10]);
  final head = ByteData(13)
    ..setUint32(0, wide)
    ..setUint32(4, high)
    ..setUint8(8, 8)
    ..setUint8(9, 6);
  part('IHDR', head.buffer.asUint8List());
  part('IDAT', ZLibCodec(level: 3).encode(raw));
  part('IEND', const []);
  return out.takeBytes();
}
