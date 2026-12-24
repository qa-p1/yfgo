import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'folder.dart';

/// `YFGO_FAKE=1` runs the whole app on the test region and on recorded answers, without the internet. Only for the computer of
/// a developer and for tests.
abstract final class Fake {
  static final bool on = Platform.environment['YFGO_FAKE'] == '1';

  /// Where the test region and the answers are.
  static String get from => Platform.environment['YFGO_FAKE_FROM'] ?? 'test';

  /// `YFGO_SET={"look.theme":"dark"}` changes settings for a picture.
  static Map<String, Object?> get settings {
    final s = on ? Platform.environment['YFGO_SET'] : null;
    return s == null ? const {} : (jsonDecode(s) as Map).cast();
  }

  /// The recorded answer of an address: `data/answers/api.transitous.org_api_v1_plan.json`. Null when there is none.
  static Future<Uint8List?> answer(Uri uri) async {
    final name = '${uri.host}${uri.path}'.replaceAll(RegExp(r'[^A-Za-z0-9.-]+'), '_');
    for (final end in ['.json', '', '.txt', '.png']) {
      final f = File('$from/data/answers/$name$end');
      if (await f.exists()) return f.readAsBytes();
    }
    return null;
  }

  /// Puts the test region among the saved ones when there is none.
  static Future<void> open() async {
    if (!on) return;
    final to = Folder.folder('regions/delhi');
    for (final f in Directory('$from/region/delhi').listSync().whereType<File>()) {
      final copy = File('${to.path}/${f.uri.pathSegments.last}');
      if (!await copy.exists() || await copy.length() != await f.length()) await f.copy(copy.path);
    }
  }
}
