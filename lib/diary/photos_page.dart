import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/open.dart';
import '../core/photo_place.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import 'diary.dart';
import 'fog_page.dart' show aside;

/// A photo with its place.
class Placed {
  const Placed(this.path, this.at, this.when);
  final String path;
  final Point at;
  final DateTime? when;
}

({Point? at, DateTime? when}) _look(String path) {
  final f = File(path).openSync();
  try {
    return photoPlace(f.readSync(420000));
  } finally {
    f.closeSync();
  }
}

/// Where a photo without a place was taken, when the diary knows where you were at that minute.
Point? whereAt(List<Seen> day, DateTime when) {
  final t = when.millisecondsSinceEpoch / 1000;
  Seen? best;
  for (final s in day) {
    if (best == null || (s.when - t).abs() < (best.when - t).abs()) best = s;
  }
  return best != null && (best.when - t).abs() < 1200 ? best.at : null;
}

/// Photos where they were taken. Nothing leaves the device, and the photos stay where they are.
class PhotosPage extends ConsumerStatefulWidget {
  const PhotosPage({super.key});
  @override
  ConsumerState<PhotosPage> createState() => _PhotosPageState();
}

class _PhotosPageState extends ConsumerState<PhotosPage> with OnMap {
  final List<Placed> _all = [];
  int _without = 0;
  bool _busy = false;

  Future<void> _choose() async {
    final l = await fromDevice(context, () => ImagePicker().pickMultiImage());
    if (l == null || l.isEmpty || !mounted) return;
    setState(() => _busy = true);
    final files = ref.read(diaryFilesProvider);
    var without = 0;
    for (final f in l) {
      final path = f.path, r = await aside(() => _look(path));
      var at = r.at;
      if (at == null && r.when != null)
        at = whereAt(await files.read(dayOf(r.when!.millisecondsSinceEpoch ~/ 1000)), r.when!);
      at == null ? without++ : _all.add(Placed(path, at, r.when));
    }
    _all.sort((a, b) => (b.when ?? DateTime(0)).compareTo(a.when ?? DateTime(0)));
    if (!mounted) return;
    setState(() {
      _busy = false;
      _without += without;
    });
    redraw();
  }

  @override
  void drawOnMap() {
    hands.mark([
      for (final (i, x) in _all.take(150).indexed) Pin(x.at, icon: 'photo', id: 'f$i', size: 0.8, order: 150 - i),
    ]);
    if (_all.isNotEmpty) hands.fit([for (final x in _all) x.at], most: 16);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider);
    return MapPage(
      head: PageTop(w('Photos on the map')),
      bottom: YfPrimaryButton(
        label: _all.isEmpty ? w('Choose photos') : w('Choose more'),
        icon: Ph.image,
        busy: _busy,
        onTap: _busy ? null : _choose,
      ),
      children: [
        if (_all.isEmpty && _without == 0)
          CalmCard(
            w('Choose some, and each one stands where it was taken.'),
            icon: Ph.image,
            detail: w(
              'The place is read from the photo, or from the diary at that minute. Nothing leaves this device.',
            ),
          ),
        if (_without > 0)
          Text(
            wn(_without, 'One photo has no place in it.', '{n} photos have no place in them.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
        if (_all.isNotEmpty)
          LayoutBuilder(
            builder: (context, box) {
              final n = (box.maxWidth / 110).floor().clamp(2, 8), wide = (box.maxWidth - 8 * (n - 1)) / n;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final x in _all.take(150))
                    YfPress(
                      onTap: () => hands.fly(x.at, zoom: 17),
                      onLongPress: x.when == null
                          ? null
                          : () => context.push('/diary', extra: dayOf(x.when!.millisecondsSinceEpoch ~/ 1000)),
                      radius: 14,
                      label: x.when == null ? w('A photo') : a.day(x.when!.millisecondsSinceEpoch ~/ 1000),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.file(
                          File(x.path),
                          width: wide,
                          height: wide,
                          fit: BoxFit.cover,
                          cacheWidth: (wide * MediaQuery.devicePixelRatioOf(context)).round(),
                          errorBuilder: (_, _, _) => ColoredBox(
                            color: p.raised,
                            child: SizedBox.square(
                              dimension: wide,
                              child: Icon(Ph.image, color: p.inkSoft),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        if (defaultTargetPlatform == TargetPlatform.android)
          Text(
            w('Some Android phones take the place out of photos before an app gets them. Then the diary helps.'),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
      ],
    );
  }
}
