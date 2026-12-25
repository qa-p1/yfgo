import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../../core/clock.dart';
import '../../core/errors.dart';
import '../../core/log.dart';
import '../../core/net/client.dart';
import '../../core/settings.dart';
import '../../core/words/words.dart';
import 'layer.dart';

/// The pictures of the rain radar: when each was taken, and where it is.
class RainFrames {
  const RainFrames(this.host, this.frames);
  final String host;
  final List<(int when, String path)> frames;

  static final about = Uri.parse('https://api.rainviewer.com/public/weather-maps.json');

  /// Reads the list of RainViewer. Past pictures, and the next half hour where they give it.
  static RainFrames read(Object? json) {
    final j = json as Map, r = (j['radar'] as Map?) ?? const {};
    return RainFrames('${j['host']}', [
      for (final k in const ['past', 'nowcast'])
        for (final f in (r[k] as List?) ?? const [])
          if (f is Map && f['time'] is num && '${f['path']}'.startsWith('/'))
            ((f['time'] as num).toInt(), '${f['path']}'),
    ]);
  }

  /// Colours that are read well on a light and a dark map, soft, with snow in its own.
  Uri at(int i, int z, int x, int y) => Uri.parse('$host${frames[i].$2}/256/$z/$x/$y/2/1_1.png');
}

final rainProvider = FutureProvider.autoDispose<RainFrames>((ref) async {
  final a = await ref.watch(clientProvider).get(RainFrames.about, why: Why.layer, keep: const Duration(minutes: 5));
  if (a.status != 200) throw AppFailure('rain', w('The rain radar cannot be reached now.'));
  if (ref.mounted) {
    final t = Timer(const Duration(minutes: 5), ref.invalidateSelf);
    ref.onDispose(t.cancel);
  }
  return RainFrames.read(a.json);
});

/// Which picture is seen. The newest past one at first.
final rainAt = NotifierProvider<RainAt, int?>(RainAt.new);

class RainAt extends Notifier<int?> {
  @override
  int? build() => null;
  void put(int? i) => state = i;
}

int rainNow(RainFrames f) {
  final i = f.frames.lastIndexWhere((x) => x.$1 <= Clock.unix + 60);
  return i < 0 ? 0 : i;
}

final rainLayer = MapLayer(
  id: 'rain',
  title: 'Rain, the last two hours',
  icon: Ph.cloudRain,
  words: 'weather radar storm snow',
  order: 30,
  online: true,
  credit: 'RainViewer',
  start: (ref, hands) {
    String? shown;
    void Function()? end;
    void off() {
      if (shown == null) return;
      hands.removeLayers([shown!], [shown!]);
      end?.call();
      shown = null;
    }

    void show(RainFrames f, int i) {
      if (f.frames.isEmpty) return off();
      final at = i.clamp(0, f.frames.length - 1), name = 'rain${f.frames[at].$1}';
      if (shown == name) return;
      final old = shown, oldEnd = end;
      end = giveFrom(ref.read(clientProvider), name, (z, x, y) => f.at(at, z, x, y), keep: const Duration(hours: 2));
      shown = name;
      hands.addLayers(
        {name: pictures(name, deepest: 7)},
        [
          {
            'id': name,
            'type': 'raster',
            'source': name,
            'below': 'road-names',
            'paint': {'raster-opacity': 0.62, 'raster-fade-duration': 0},
          },
        ],
      );
      if (old != null) {
        // The old picture stays until the new one is there, so nothing blinks.
        Timer(const Duration(milliseconds: 450), () {
          hands.removeLayers([old], [old]);
          oldEnd?.call();
        });
      }
    }

    final subs = [
      ref.listen(rainProvider, (_, a) {
        final f = a.value;
        if (f != null) show(f, ref.read(rainAt) ?? rainNow(f));
        if (a.hasError) Log.say('rain', AppFailure.of(a.error!).code);
      }, fireImmediately: true),
      ref.listen(rainAt, (_, i) {
        final f = ref.read(rainProvider).value;
        if (f != null) show(f, i ?? rainNow(f));
      }),
    ];
    return () {
      for (final s in subs) {
        s.close();
      }
      off();
      ref.read(rainAt.notifier).put(null);
    };
  },
  control: (context) => const RainTime(),
);

/// A line of time under the rain: pull it, or let it run.
class RainTime extends ConsumerStatefulWidget {
  const RainTime({super.key, this.runs = false});

  /// Moves by itself from the start.
  final bool runs;
  @override
  ConsumerState<RainTime> createState() => _RainTimeState();
}

class _RainTimeState extends ConsumerState<RainTime> {
  Timer? _runs;
  bool _began = false;

  @override
  void dispose() {
    _runs?.cancel();
    super.dispose();
  }

  void _run(RainFrames f) {
    if (_runs != null) {
      _runs!.cancel();
      return setState(() => _runs = null);
    }
    setState(() {
      _runs = Timer.periodic(const Duration(milliseconds: 600), (_) {
        final i = ref.read(rainAt) ?? rainNow(f);
        ref.read(rainAt.notifier).put((i + 1) % f.frames.length);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(rainProvider), a = ref.watch(amountsProvider), p = context.yf;
    return f.when(
      loading: () => const SizedBox(height: YfSize.minTap),
      error: (e, _) => Text(AppFailure.of(e).say, style: YfType.caption.copyWith(color: p.inkSoft)),
      data: (f) {
        if (f.frames.isEmpty) return const SizedBox.shrink();
        if (widget.runs && !_began && !context.yfCalm) {
          _began = true;
          WidgetsBinding.instance.addPostFrameCallback((_) => mounted && _runs == null ? _run(f) : null);
        }
        final i = (ref.watch(rainAt) ?? rainNow(f)).clamp(0, f.frames.length - 1);
        return Row(
          children: [
            YfIconButton(
              icon: _runs == null ? Ph.play : Ph.pause,
              label: _runs == null ? w('Let it run') : w('Stop'),
              onTap: () => _run(f),
            ),
            Expanded(
              child: Slider(
                value: i.toDouble(),
                max: (f.frames.length - 1).toDouble().clamp(1, 1000),
                divisions: f.frames.length > 2 ? f.frames.length - 1 : 1,
                semanticFormatterCallback: (v) => a.hour(f.frames[v.round().clamp(0, f.frames.length - 1)].$1),
                onChanged: (v) => ref.read(rainAt.notifier).put(v.round()),
              ),
            ),
            SizedBox(
              width: 64,
              child: Text(
                a.hour(f.frames[i].$1),
                textAlign: TextAlign.end,
                style: YfType.numberSmall.copyWith(fontSize: 14, color: p.inkSoft),
              ),
            ),
          ],
        );
      },
    );
  }
}
