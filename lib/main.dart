import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/frames.dart';
import 'core/opened.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  Opened.args = args;
  Frames.start();
  await startYfgo();
  Frames.mark('ready');
  runApp(ProviderScope(retry: (_, _) => null, overrides: appOverrides, child: const YfgoApp()));
}
