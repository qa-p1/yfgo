import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

/// A PDF of pages that are pictures: any font and any script looks right in every program. Each page is packed at once, so a long
/// book needs the memory of one page.
class PdfPages {
  PdfPages({required this.wide, required this.high, this.scale = 150 / 25.4});

  /// Millimetres of the paper, and dots for each of them.
  final double wide, high, scale;
  final _pages = <(int, int, Uint8List)>[];
  int get length => _pages.length;

  /// Draws one page. The canvas counts in millimetres.
  Future<void> page(void Function(ui.Canvas c) draw) async {
    final w = (wide * scale).round(), h = (high * scale).round(), rec = ui.PictureRecorder();
    final c = ui.Canvas(rec, ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()))..scale(scale);
    draw(c);
    final drawn = rec.endRecording(), i = await drawn.toImage(w, h);
    final b = (await i.toByteData())!.buffer.asUint8List();
    i.dispose();
    drawn.dispose();
    _pages.add((w, h, await _packed(b)));
  }

  static Future<Uint8List> _packed(Uint8List rgba) {
    final t = TransferableTypedData.fromList([rgba]);
    return Isolate.run(() {
      final b = t.materialize().asUint8List(), out = Uint8List(b.length ~/ 4 * 3);
      for (var i = 0, j = 0; i < b.length; i += 4) {
        out[j++] = b[i];
        out[j++] = b[i + 1];
        out[j++] = b[i + 2];
      }
      return Uint8List.fromList(zlib.encode(out));
    });
  }

  Uint8List done() {
    const mm = 72 / 25.4;
    final out = BytesBuilder(), at = <int>[];
    void put(String t) => out.add(latin1.encode(t));
    void object(String head, [List<int>? stream]) {
      at.add(out.length);
      put('${at.length} 0 obj\n');
      if (stream == null) {
        put('$head\nendobj\n');
      } else {
        put('<<$head /Length ${stream.length}>>\nstream\n');
        out.add(stream);
        put('\nendstream\nendobj\n');
      }
    }

    final w = (wide * mm).toStringAsFixed(2), h = (high * mm).toStringAsFixed(2);
    put('%PDF-1.4\n%\xE2\xE3\xCF\xD3\n');
    object('<</Type /Catalog /Pages 2 0 R>>');
    object(
      '<</Type /Pages /Count ${_pages.length} /Kids [${[for (var i = 0; i < _pages.length; i++) '${3 + i * 3} 0 R'].join(' ')}]>>',
    );
    for (final (i, (pw, ph, b)) in _pages.indexed) {
      final n = 3 + i * 3;
      object(
        '<</Type /Page /Parent 2 0 R /MediaBox [0 0 $w $h] /Contents ${n + 1} 0 R '
        '/Resources <</XObject <</P ${n + 2} 0 R>>>>>>',
      );
      object('', latin1.encode('q $w 0 0 $h 0 0 cm /P Do Q'));
      object(
        '/Type /XObject /Subtype /Image /Width $pw /Height $ph /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode',
        b,
      );
    }
    final list = out.length;
    put('xref\n0 ${at.length + 1}\n0000000000 65535 f \n');
    for (final x in at) {
      put('${x.toString().padLeft(10, '0')} 00000 n \n');
    }
    put('trailer\n<</Size ${at.length + 1} /Root 1 0 R>>\nstartxref\n$list\n%%EOF\n');
    return out.takeBytes();
  }
}
