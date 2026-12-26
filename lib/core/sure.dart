import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

/// Waits for what a provider makes, and holds it awake for so long. What nobody listens to sleeps: when something that it is made
/// from changes in the middle, such as the saved maps, it would not be made again, and who only reads it would wait for ever.
Future<T> _sure<T>(ProviderContainer box, ProviderListenable<Future<T>> p) async {
  final held = box.listen(p, (_, _) {});
  try {
    return await held.read();
  } finally {
    held.close();
  }
}

extension SureRef on Ref {
  Future<T> sure<T>(ProviderListenable<Future<T>> p) => _sure(container, p);
}

extension SureWidgetRef on WidgetRef {
  Future<T> sure<T>(ProviderListenable<Future<T>> p) => _sure(ProviderScope.containerOf(context, listen: false), p);
}
