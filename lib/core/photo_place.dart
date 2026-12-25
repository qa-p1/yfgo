import 'dart:typed_data';

import 'point.dart';

/// Where and when a photo was taken, read on this device from what the camera wrote into it. JPEG and HEIC hold it in the same way.
({Point? at, DateTime? when}) photoPlace(Uint8List b) {
  const none = (at: null, when: null);
  // "Exif", two noughts, and then a small TIFF. It stands near the start.
  final end = b.length - 16 < 400000 ? b.length - 16 : 400000;
  for (var i = 0; i < end; i++) {
    if (b[i] != 0x45 || b[i + 1] != 0x78 || b[i + 2] != 0x69 || b[i + 3] != 0x66 || b[i + 4] != 0 || b[i + 5] != 0)
      continue;
    try {
      final r = _Tiff(ByteData.sublistView(b, i + 6)).read();
      if (r != null) return r;
    } on RangeError {
      return none;
    }
  }
  return none;
}

class _Tiff {
  _Tiff(this.d);
  final ByteData d;
  Endian _e = Endian.little;

  ({Point? at, DateTime? when})? read() {
    final m = d.getUint16(0);
    if (m != 0x4949 && m != 0x4d4d) return null;
    _e = m == 0x4949 ? Endian.little : Endian.big;
    if (d.getUint16(2, _e) != 42) return null;
    final top = _list(d.getUint32(4, _e)), gps = top[0x8825], exif = top[0x8769];
    Point? at;
    DateTime? when;
    if (gps != null) {
      final g = _list(d.getUint32(gps + 8, _e));
      final lat = _angle(g[2]), lon = _angle(g[4]);
      if (lat != null && lon != null && (lat != 0 || lon != 0)) {
        at = (_letter(g[3]) == 'W' ? -lon : lon, _letter(g[1]) == 'S' ? -lat : lat);
        if (at.$1.abs() > 180 || at.$2.abs() > 90) at = null;
      }
    }
    final x = exif == null ? const <int, int>{} : _list(d.getUint32(exif + 8, _e)), t = x[0x9003] ?? top[0x0132];
    if (t != null) {
      final p = d.getUint32(t + 8, _e), s = String.fromCharCodes([for (var i = 0; i < 19; i++) d.getUint8(p + i)]);
      when = DateTime.tryParse(
        s.replaceFirstMapped(RegExp(r'^(\d{4}):(\d\d):(\d\d) '), (m) => '${m[1]}-${m[2]}-${m[3]} '),
      );
    }
    return (at: at, when: when);
  }

  /// Tags of a list and where each entry stands.
  Map<int, int> _list(int at) => {
    for (var i = 0, n = d.getUint16(at, _e); i < n && i < 500; i++) d.getUint16(at + 2 + i * 12, _e): at + 2 + i * 12,
  };

  String _letter(int? at) => at == null ? '' : String.fromCharCode(d.getUint8(at + 8));

  /// Degrees, minutes and seconds, each as a fraction.
  double? _angle(int? at) {
    if (at == null) return null;
    final p = d.getUint32(at + 8, _e);
    var sum = 0.0;
    for (var i = 0; i < 3; i++) {
      final a = d.getUint32(p + i * 8, _e), b = d.getUint32(p + i * 8 + 4, _e);
      if (b == 0) return i == 0 ? null : sum;
      sum += a / b / const [1, 60, 3600][i];
    }
    return sum;
  }
}
