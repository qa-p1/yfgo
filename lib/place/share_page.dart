import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';
import 'package:share_plus/share_plus.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/entries.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/log.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/kinds.dart';
import '../map/looks/kind_colours.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';

/// The forms in which a place goes to somebody. Nobody needs yfgo to open one.
abstract final class ShareForms {
  /// Opens in every map app.
  static String geo(Spot s) {
    final p = '${s.at.$2.toStringAsFixed(6)},${s.at.$1.toStringAsFixed(6)}';
    return s.name.isEmpty ? 'geo:$p' : 'geo:$p?q=$p(${Uri.encodeComponent(s.name)})';
  }

  /// Opens in every browser.
  static String web(Spot s) {
    final la = s.at.$2.toStringAsFixed(6), lo = s.at.$1.toStringAsFixed(6);
    return 'https://www.openstreetmap.org/?mlat=$la&mlon=$lo#map=18/$la/$lo';
  }

  static String words(Spot s, {String address = ''}) {
    final plus = yfWriteCode(lon: s.at.$1, lat: s.at.$2, form: YfForm.plus);
    final pin = yfWriteCode(lon: s.at.$1, lat: s.at.$2, form: YfForm.digipin);
    return [
      if (s.name.isNotEmpty) s.name,
      if (address.isNotEmpty) address,
      if (pin.isNotEmpty) 'DIGIPIN $pin' else plus,
      web(s),
    ].join('\n');
  }
}

/// "Share a place": a card with a picture, a link, a code to scan, or plain words.
class SharePage extends ConsumerStatefulWidget {
  const SharePage({super.key, required this.spot});
  final Spot spot;
  @override
  ConsumerState<SharePage> createState() => _SharePageState();
}

class _SharePageState extends ConsumerState<SharePage> with OnMap {
  bool _busy = false;
  Spot get s => widget.spot;

  @override
  void drawOnMap() => hands.mark([Pin(s.at, icon: s.kind)]);

  String get _address => [s.street, s.area].where((x) => x.isNotEmpty).join(', ');

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) showYfToast(context, w('Copied.'));
  }

  Future<void> _send({String? text, List<XFile>? files}) async {
    try {
      final box = context.findRenderObject() as RenderBox?;
      await SharePlus.instance.share(
        ShareParams(
          text: text,
          files: files,
          subject: s.title,
          sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & const Size(200, 200),
        ),
      );
    } on Object catch (e) {
      Log.warn('share', e);
      if (text != null) return _copy(text); // a computer without a share window
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
  }

  Future<void> _picture() async {
    setState(() => _busy = true);
    try {
      final map = await hands.picture();
      final png = await placeCard(s, map == null ? null : Uint8List.fromList(map), _address);
      final f = File('${Folder.folder('share').path}/yfgo.png');
      await f.writeAsBytes(png, flush: true);
      if (!mounted) return;
      if (Platform.isLinux) {
        final to = File('${Platform.environment['HOME'] ?? Folder.root.path}/Pictures/yfgo-place.png');
        await to.parent.create(recursive: true);
        await f.copy(to.path);
        if (mounted) showYfToast(context, w('Saved in {path}', {'path': to.path}));
      } else {
        await _send(files: [XFile(f.path, mimeType: 'image/png')]);
      }
    } on Object catch (e) {
      Log.warn('share', e);
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    Widget row(IconData icon, String title, String under, VoidCallback onTap, {String? copy}) => PlainRow(
      lead: YfBadge(icon),
      title: PlainRow.titleText(context, title),
      under: PlainRow.underText(context, under, lines: 3),
      onTap: onTap,
      trailing: copy == null ? null : YfIconButton(icon: Ph.copy, label: w('Copy'), onTap: () => _copy(copy)),
    );
    final words = ShareForms.words(s, address: _address);
    return MapPage(
      head: PageTop(w('Share {place}', {'place': s.title})),
      children: [
        RowsCard([
          row(
            Ph.linkSimple,
            w('A link for any browser'),
            ShareForms.web(s),
            () => _send(text: ShareForms.web(s)),
            copy: ShareForms.web(s),
          ),
          row(
            Ph.mapPin,
            w('A link that opens in any map app'),
            ShareForms.geo(s),
            () => _send(text: ShareForms.geo(s)),
            copy: ShareForms.geo(s),
          ),
          row(Ph.chatCircle, w('As words'), words.replaceAll('\n', ', '), () => _send(text: words), copy: words),
          row(
            Ph.image,
            w('As a picture'),
            _busy ? w('One moment') : w('A small map with the name'),
            _busy ? () {} : _picture,
          ),
          if (hasPage(ref, '/make/poster'))
            row(Ph.paintBrush, w('As a poster'), w('Large, to print'), () => context.push('/make/poster', extra: s)),
        ]),
        YfCard(
          child: Column(
            spacing: 12,
            children: [
              QrCard(ShareForms.geo(s)),
              Text(
                w('Point a camera at it. It works without internet, and nobody needs yfgo.'),
                textAlign: TextAlign.center,
                style: YfType.caption.copyWith(color: p.inkSoft),
              ),
            ],
          ),
        ),
        if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS)
          RowsCard([
            row(
              Ph.broadcast,
              w('To someone near'),
              Platform.isAndroid
                  ? w('With Quick Share: hold the phones together, no internet needed')
                  : w('With AirDrop: hold the phones together, no internet needed'),
              () => _send(text: words),
            ),
          ]),
      ],
    );
  }
}

/// A code that any camera reads, always dark on white so that it can be read.
class QrCard extends StatelessWidget {
  const QrCard(this.data, {super.key, this.size = 220});
  final String data;
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: w('A code to scan'),
    child: Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: signEdge, borderRadius: BorderRadius.circular(YfRadii.chip)),
      child: CustomPaint(painter: _QrPainter(data)),
    ),
  );
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.data) : _code = QrImage(QrCode(payload: QrPayload.fromString(data)));
  final String data;
  final QrImage _code;
  @override
  void paint(Canvas canvas, Size size) {
    final n = _code.moduleCount, c = size.width / n, ink = Paint()..color = signInk;
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        // A hair wider, or thin white lines are seen between them.
        if (_code.isDark(y, x)) canvas.drawRect(Rect.fromLTWH(x * c, y * c, c + 0.3, c + 0.3), ink);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.data != data;
}

/// The picture to share: the map, and under it the name, the kind and the credit.
Future<Uint8List> placeCard(Spot s, Uint8List? map, String address) async {
  const wide = 1080.0, high = 1080.0, under = 260.0;
  final rec = ui.PictureRecorder(), c = Canvas(rec);
  c.drawRect(const Rect.fromLTWH(0, 0, wide, high), Paint()..color = signEdge);
  if (map != null) {
    final i = (await (await ui.instantiateImageCodec(map)).getNextFrame()).image;
    // The pin is in the middle of the free part of the map: that part is cut out.
    const ratio = wide / (high - under);
    var w = i.width.toDouble(), h = w / ratio;
    if (h > i.height * 0.6) {
      h = i.height * 0.6;
      w = h * ratio;
    }
    c.drawImageRect(
      i,
      Rect.fromLTWH((i.width - w) / 2, 0, w, h),
      const Rect.fromLTWH(0, 0, wide, high - under),
      Paint()..filterQuality = FilterQuality.high,
    );
  }
  void text(String t, double x, double y, TextStyle style, {int lines = 1, double most = wide - 120}) {
    final p = TextPainter(
      text: TextSpan(text: t, style: style),
      maxLines: lines,
      ellipsis: '…',
      textDirection: Words.rightToLeft ? TextDirection.rtl : TextDirection.ltr,
    )..layout(maxWidth: most);
    p.paint(c, Offset(x, y));
  }

  final ink = YfBrand.yfgo.light.ink, soft = YfBrand.yfgo.light.inkSoft;
  const top = high - under;
  text(s.title, 60, top + 40, YfType.headline.copyWith(fontSize: 64, color: ink));
  text(
    [Kinds.of(s.kind).title, if (address.isNotEmpty) address].join(', '),
    60,
    top + 126,
    YfType.body.copyWith(fontSize: 34, color: soft),
  );
  text(
    '${s.at.$2.toStringAsFixed(5)}, ${s.at.$1.toStringAsFixed(5)}',
    60,
    top + 186,
    YfType.strong.copyWith(fontSize: 28, color: ink),
  );
  text('© OpenStreetMap, yfgo', wide - 380, top + 186, YfType.body.copyWith(fontSize: 28, color: soft), most: 340);
  final out = await rec.endRecording().toImage(wide.round(), high.round());
  return Uint8List.sublistView((await out.toByteData(format: ui.ImageByteFormat.png))!);
}
