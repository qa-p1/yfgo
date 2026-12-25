import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/leave.dart';
import '../core/open.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';
import '../search/search.dart';

/// Reads a square code: a place of a friend, a saved map, or any link. With [give] it hands the text back to the page that
/// asked, and opens it itself otherwise. Everything happens on the device.
class ScanPage extends StatefulWidget {
  const ScanPage({super.key, this.give = false});
  final bool give;

  /// Where a camera can be read. Others paste the text.
  static bool can = Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  late final MobileScannerController? _camera = ScanPage.can
      ? MobileScannerController(formats: const [BarcodeFormat.qrCode, BarcodeFormat.aztec, BarcodeFormat.dataMatrix])
      : null;
  bool _done = false;

  @override
  void dispose() {
    _camera?.dispose();
    super.dispose();
  }

  void _found(String? text) {
    final s = text?.trim() ?? '';
    if (_done || s.isEmpty || !mounted) return;
    _done = true;
    HapticFeedback.mediumImpact();
    if (widget.give) return leave(context, s);
    leave(context);
    Search.ask(context, s);
  }

  Future<void> _picture() async {
    final f = await fromDevice(context, () => ImagePicker().pickImage(source: ImageSource.gallery));
    if (f == null) return;
    final a = await _camera!.analyzeImage(f.path);
    final s = a?.barcodes.map((b) => b.rawValue).nonNulls.firstOrNull;
    if (!mounted) return;
    s == null ? showYfToast(context, w('There is no code in this picture.')) : _found(s);
  }

  Future<void> _paste() async {
    final t = (await Clipboard.getData('text/plain'))?.text ?? '';
    if (!mounted) return;
    t.trim().isEmpty ? showYfToast(context, w('There is nothing to paste.')) : _found(t);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, camera = _camera;
    return MapPage(
      rest: SheetRest.full,
      head: PageTop(w('Scan a code')),
      children: [
        if (camera == null)
          CalmCard(
            w('yfgo cannot use a camera on this kind of device.'),
            icon: Ph.cameraSlash,
            detail: w('Copy the link of a place on the other device and paste it here.'),
          )
        else ...[
          Text(
            w('Hold the square code of a friend, a poster or a saved map in the frame.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: AspectRatio(
              aspectRatio: 1,
              child: MobileScanner(
                controller: camera,
                onDetect: (c) => _found(c.barcodes.map((b) => b.rawValue).nonNulls.firstOrNull),
                placeholderBuilder: (_) => ColoredBox(color: p.surface),
                errorBuilder: (_, e) => ColoredBox(
                  color: p.surface,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        e.errorCode == MobileScannerErrorCode.permissionDenied
                            ? w('yfgo may not use the camera. You can choose a picture, or paste the link.')
                            : w('The camera does not start. You can choose a picture, or paste the link.'),
                        textAlign: TextAlign.center,
                        style: YfType.body.copyWith(color: p.ink),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          YfQuietButton(label: w('Choose a picture'), icon: Ph.image, onPage: true, onTap: _picture),
        ],
        YfQuietButton(label: w('Paste a link'), icon: Ph.clipboardText, onPage: true, onTap: _paste),
      ],
    );
  }
}
