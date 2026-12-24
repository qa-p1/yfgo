import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import '../net/client.dart';
import '../words/words.dart';

/// The bytes of a picture from the internet, kept for 30 days. Everything goes through the one client.
final pictureProvider = FutureProvider.autoDispose.family<Uint8List, (String, Why)>((ref, ask) async {
  final a = await ref
      .watch(clientProvider)
      .get(Uri.parse(ask.$1), why: ask.$2, keep: const Duration(days: 30), limit: const Duration(seconds: 30));
  if (a.status != 200 || a.bytes.isEmpty) throw StateError('picture');
  return a.bytes;
});

/// A picture from the internet: a calm field while it comes, a sign when it does not.
class NetPicture extends ConsumerWidget {
  const NetPicture(this.url, {super.key, required this.label, this.why = Why.picture, this.fit = BoxFit.cover});
  final String url, label;
  final Why why;
  final BoxFit fit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf;
    Widget field([Widget? child]) => ColoredBox(
      color: p.raised,
      child: Center(child: child),
    );
    return Semantics(
      image: true,
      label: label,
      child: ref
          .watch(pictureProvider((url, why)))
          .when(
            data: (b) => Image.memory(
              b,
              fit: fit,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => field(Icon(Ph.imageBroken, color: p.inkFaint)),
            ),
            loading: field,
            error: (_, _) =>
                field(Icon(Ph.imageBroken, color: p.inkFaint, semanticLabel: w('The picture did not come'))),
          ),
    );
  }
}
