import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yf_kit/yf_kit.dart';

import 'errors.dart';
import 'log.dart';
import 'words/words.dart';

/// Opens an address, a number or a mail with the app of the device for it. Where there is none, it is copied, and that is said.
Future<void> openOut(BuildContext context, String to) async {
  final u = Uri.tryParse(to.contains(':') ? to : 'https://$to');
  try {
    if (u != null && await launchUrl(u, mode: LaunchMode.externalApplication)) return;
  } on Object catch (e) {
    Log.warn('open', e);
  }
  final words = u == null || !const {'tel', 'mailto', 'sms'}.contains(u.scheme) ? to : u.path;
  await Clipboard.setData(ClipboardData(text: words));
  if (context.mounted) showYfToast(context, w('This device cannot open it. It is copied.'));
}

/// Asks the device for something of the person: a file, a folder. Null when they went back. A device that cannot is said.
Future<T?> fromDevice<T>(BuildContext context, Future<T?> Function() ask) async {
  try {
    return await ask();
  } on Object catch (e) {
    Log.warn('device', e);
    if (context.mounted) {
      showYfToast(context, e is AppFailure ? e.say : w('This device did not let yfgo choose anything.'));
    }
    return null;
  }
}

/// Hands words or files to another app, through the share window of the device. An iPad wants to know where on the screen it
/// comes from. Throws where there is no such window.
Future<void> handOver({String? text, List<String> files = const [], String? name, String? subject}) async {
  final view = WidgetsBinding.instance.platformDispatcher.views.first, size = view.physicalSize / view.devicePixelRatio;
  await SharePlus.instance.share(
    ShareParams(
      text: text,
      files: files.isEmpty ? null : [for (final f in files) XFile(f, name: name)],
      subject: subject,
      sharePositionOrigin: Rect.fromCenter(center: Offset(size.width / 2, size.height * 0.75), width: 2, height: 2),
    ),
  );
}

/// The same for a button. Where it does not work, words are copied, and that is said.
Future<void> sendOut(BuildContext context, {String? text, List<String> files = const [], String? subject}) async {
  try {
    await handOver(text: text, files: files, subject: subject);
  } on Object catch (e) {
    Log.warn('share', e);
    if (text != null) await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    showYfToast(context, text != null ? w('Copied.') : w('This device cannot send it.'));
  }
}
