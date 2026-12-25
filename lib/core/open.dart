import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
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
