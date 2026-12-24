import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await startYfgo();
  runApp(ProviderScope(retry: (_, _) => null, overrides: appOverrides, child: const YfgoApp()));
}
