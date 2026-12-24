import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import 'recorder.dart';

/// The dash recorder: the last three minutes, kept with one tap.
class RecorderPage extends ConsumerWidget {
  const RecorderPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(recorderProvider), n = ref.read(recorderProvider.notifier), p = context.yf;
    final films = Recorder.films(), m = ref.watch(amountsProvider), c = v.camera;
    return MapPage(
      head: PageTop(w('Dash recorder')),
      bottom: v.on
          ? YfPrimaryButton(
              label: w('Keep the last minutes'),
              icon: Ph.downloadSimple,
              onTap: () async {
                await n.keep();
                if (context.mounted) showYfToast(context, w('Kept on this device.'));
              },
            )
          : YfPrimaryButton(label: w('Start'), icon: Ph.record, onTap: n.start),
      children: [
        if (v.failed)
          Text(
            w('The camera does not start. Is it allowed, and does no other app use it?'),
            style: YfType.body.copyWith(color: p.warn),
          ),
        if (v.on && c != null && c.value.isInitialized)
          ClipRRect(
            borderRadius: BorderRadius.circular(YfRadii.card),
            child: SizedBox(
              height: 220,
              width: double.infinity,
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: c.value.previewSize?.height ?? 720,
                  height: c.value.previewSize?.width ?? 1280,
                  child: CameraPreview(c),
                ),
              ),
            ),
          ),
        Text(
          v.on
              ? w('It runs while yfgo is on the screen. What is older than three minutes is deleted.')
              : w('Put the phone where the camera sees the road. Only the last three minutes stay, until you tap.'),
          style: YfType.body.copyWith(color: p.inkSoft),
        ),
        if (v.on) YfQuietButton(label: w('Stop'), icon: Ph.stop, onPage: true, onTap: n.stop),
        if (films.isNotEmpty) ...[
          YfSection(w('Kept')),
          YfCard.rows([
            for (final f in films.take(40))
              YfRow(
                icon: Ph.filmStrip,
                title: f.uri.pathSegments.last.replaceFirst('.mp4', ''),
                detail: m.bytes(f.lengthSync()),
                trailing: YfIconButton(icon: Ph.trash, label: w('Delete this film'), onTap: () => n.remove(f)),
                onTap: () => SharePlus.instance.share(
                  ShareParams(
                    files: [
                      XFile(f.path),
                      if (File(f.path.replaceFirst('.mp4', '.json')).existsSync())
                        XFile(f.path.replaceFirst('.mp4', '.json')),
                    ],
                  ),
                ),
              ),
          ]),
        ],
      ],
    );
  }
}
