import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/bridge/api/sky.dart';
import '../core/clock.dart';
import '../core/frames.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/settings.dart';
import '../core/sheet/covered.dart';
import '../core/ui/colours.dart';
import '../core/words/words.dart';
import 'hands.dart';
import 'layers/layer.dart' show layersProvider;
import 'looks/kind_colours.dart';
import 'looks/look.dart';
import 'me.dart';
import 'signs.dart';
import 'style.dart';
import 'tiles.dart';

const lookSetting = Setting('map.look', 'Calm');

/// Night comes by itself when the app is dark.
const nightByItself = Setting('map.night', true);
const threeSetting = Setting('map.three', true);
const namesSetting = Setting('map.names', 'mine');
const wordsSetting = Setting('map.words', 1.0);
const hideSetting = Setting<List<String>>('map.hide', []);
const cycleSetting = Setting('map.cycle', false);
const housesSetting = Setting('map.houses', false);
const bordersSetting = Setting('map.borders', true);
const terrainSetting = Setting('map.terrain', false);
const eyesSetting = Setting('map.eyes', false);

/// How fast you are while you move, on the map itself, without directions.
const speedSetting = Setting('map.speed', true);

/// A strip at the right edge zooms.
const edgeSetting = Setting('map.edge', false);
const _view = Setting<List<Object?>>('map.view', []);

/// The person's own look, from "Your own look": its colours by name, empty when there is none.
const ownLook = Setting<Map<String, Object?>>('map.own', {});

/// The map of the app. There is one, under all pages.
final mapProvider = Provider<MapHands>((ref) {
  final h = MapHands();
  final v = Settings.early(_view);
  if (v.length == 3) {
    h.cam.value = Cam(((v[0]! as num).toDouble(), (v[1]! as num).toDouble()), (v[2]! as num).toDouble());
  }
  MapTiles.middle = () => h.middle;
  ref.onDispose(h.dispose);
  return h;
});

/// Whether the sun is down where you are, or where the map is when nobody knows. Looked at each minute.
final sunDownProvider = NotifierProvider<SunDown, bool>(SunDown.new);

class SunDown extends Notifier<bool> {
  @override
  bool build() {
    final t = Timer.periodic(const Duration(minutes: 1), (_) => state = _now());
    ref.onDispose(t.cancel);
    return _now();
  }

  /// Under the horizon by its upper edge and the bending of the air.
  bool _now() {
    final at = ref.read(meProvider).at ?? ref.read(mapProvider).middle;
    return yfSun(lon: at.$1, lat: at.$2, when: Clock.unix).height < -0.833;
  }
}

/// After sunset the map and all pages turn dark together, unless the person chose light or dark themselves.
bool eveningNow(WidgetRef ref) =>
    ref.watch(setting(themeSetting)) == 'system' && ref.watch(setting(nightByItself)) && ref.watch(sunDownProvider);

/// The look a style is made from now.
Look lookNow(WidgetRef ref, bool dark) {
  final page = ref.watch(pageLook), name = page.isEmpty ? ref.watch(setting(lookSetting)) : page;
  final chosen = ref.watch(hourProvider);
  if (ref.watch(setting(nightByItself)) &&
      (chosen == null ? dark || eveningNow(ref) : !chosen) &&
      const {'Calm', 'Bright', 'Paper', 'Metro'}.contains(name))
    return Look.night;
  if (name == 'Own') {
    final o = ref.watch(setting(ownLook));
    if (o.isNotEmpty) return Look.fromJson(o);
  }
  return Look.of(name);
}

/// The look that a page wants while it is on top, such as the one for the map of the metro. Empty: the one of the person.
final pageLook = NotifierProvider<PageLook, String>(PageLook.new);

class PageLook extends Notifier<String> {
  @override
  String build() => '';
  void set(String look) {
    if (ref.mounted) state = look;
  }
}

/// A page that wants the dark map whatever the theme is: the screen for the car.
final nightProvider = NotifierProvider<Night, bool>(Night.new);

class Night extends Notifier<bool> {
  @override
  bool build() => false;
  void set({required bool on}) {
    if (ref.mounted) state = on;
  }
}

/// Whether it is day at the hour that a page shows, such as the one of the sun. Null: it is now.
final hourProvider = NotifierProvider<ShownHour, bool?>(ShownHour.new);

class ShownHour extends Notifier<bool?> {
  @override
  bool? build() => null;
  void put(bool? day) {
    if (ref.mounted) state = day;
  }
}

/// The language of the state in the middle of the map. It changes when the map goes to another one.
final localProvider = NotifierProvider<LocalNow, String>(LocalNow.new);

class LocalNow extends Notifier<String> {
  Timer? _soon;

  @override
  String build() {
    final h = ref.watch(mapProvider);
    void moved() {
      _soon?.cancel();
      _soon = Timer(const Duration(milliseconds: 600), () => state = _of(h));
    }

    h.cam.addListener(moved);
    ref.onDispose(() {
      _soon?.cancel();
      h.cam.removeListener(moved);
    });
    return _of(h);
  }

  static String _of(MapHands h) {
    final at = h.middle, z = yfZone(lon: at.$1, lat: at.$2, when: Clock.unix);
    return localLanguage(z.country, z.state);
  }
}

/// Shows the map and gives it to [MapHands]. It pads itself with what pages cover.
class YfMap extends ConsumerStatefulWidget {
  const YfMap({super.key, this.hands, this.look, this.still = false, this.gestures = true});

  /// Widget tests have no engine for the map: they see a plain field in its place, and [MapHands] keeps what is drawn.
  static bool plain = false;

  /// Another map than the one of the app: for comparing, tabs and pictures.
  final MapHands? hands;
  final Look? look;

  /// No own sign for you, and no gestures that turn it.
  final bool still;
  final bool gestures;

  @override
  ConsumerState<YfMap> createState() => _YfMapState();
}

class _YfMapState extends ConsumerState<YfMap> {
  late final MapHands hands = widget.hands ?? ref.read(mapProvider);
  Timer? _keep, _soon;
  String? _made;
  StyleWish? _wish;

  /// The map was moved by somebody, or it stands for a while: from then on its picture stays where it is.
  bool _seen = false;

  static const start = Cam((77.21795, 28.63165), 3);

  @override
  void initState() {
    super.initState();
    MapTiles.install();
    _soon = Timer(const Duration(seconds: 2), () => _seen = true);
    if (hands.cam.value == null) {
      final at = ref.read(meProvider).at;
      hands.cam.value = at == null ? start : Cam(at, 15.2);
    }
  }

  @override
  void dispose() {
    _keep?.cancel();
    _soon?.cancel();
    final m = hands.engine;
    if (m != null) hands.detach(m);
    super.dispose();
  }

  void _moved(ml.CameraPosition c) {
    Frames.count('camera');
    hands.cam.value = Cam((c.center.lon, c.center.lat), c.zoom, bearing: c.bearing, pitch: c.pitch);
    if (widget.hands != null) return;
    _keep?.cancel();
    _keep = Timer(const Duration(seconds: 1), () {
      ref.read(settingsProvider.notifier).put(_view, [c.center.lon, c.center.lat, c.zoom]);
    });
  }

  Future<void> _tap(ml.Geographic at, Offset on, {bool long = false}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final p = (at.lon, at.lat);
    hands.tapped(MapTap(p, on, long: long, what: long ? const [] : await hands.thingsAt(on)));
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(nightProvider) ? coloursOf(ref.watch(setting(colourSetting))).$2 : context.yf;
    if (YfMap.plain) hands.plain = MediaQuery.sizeOf(context);
    if (YfMap.plain) return ColoredBox(color: colourOf(lookNow(ref, p.isDark).land));
    final names = ref.watch(setting(namesSetting));
    final look = widget.look ?? lookNow(ref, p.isDark);
    // The way and you are black on a light map and white on a dark one, whatever the pages look like.
    final both = coloursOf(ref.watch(setting(colourSetting))), own = look.dark ? both.$2 : both.$1;
    final wish = StyleWish(
      look: look,
      accent: hex(own.accent),
      words: ref.watch(setting(wordsSetting)) * MediaQuery.textScalerOf(context).scale(1).clamp(1, 1.6),
      names: Names.values.firstWhere((n) => n.name == names, orElse: () => Names.mine),
      language: Words.language,
      local: names == 'mine' ? '' : ref.watch(localProvider),
      three: ref.watch(setting(threeSetting)),
      cycle: ref.watch(setting(cycleSetting)),
      houses: ref.watch(setting(housesSetting)),
      borders: ref.watch(setting(bordersSetting)),
      terrain: ref.watch(setting(terrainSetting)),
      old: ref.watch(layersProvider).contains('old'),
      hide: ref.watch(setting(hideSetting)),
      colourBlind: ref.watch(setting(eyesSetting)),
    );
    ref.watch(piecesProvider);
    Signs.accent = own.accent;
    Signs.onAccent = own.onAccent;
    // A new style is made only when a wish changed. What pages draw goes straight to the map.
    if (_wish != wish || _made == null) {
      _wish = wish;
      hands.made(wish.look);
      _made = mapStyle(wish, drawn: hands.drawn, sources: hands.sources, layers: hands.layers);
    }
    hands.still = MediaQuery.disableAnimationsOf(context);
    final c = hands.cam.value!;
    return Semantics(
      label: w('Map'),
      child: ValueListenableBuilder(
        valueListenable: widget.hands == null ? Covered.rest : hands.covered,
        builder: (context, cover, _) => ListenableBuilder(
          listenable: Listenable.merge([hands.rate, hands.byHand]),
          builder: (context, _) => ml.MapLibreMap(
            options: ml.MapOptions(
              maxFrameRate: hands.byHand.value ? null : hands.rate.value,
              style: ml.MapStyle.json(_made!),
              initCamera: ml.CameraUpdate.position(
                center: ml.Geographic(lon: c.at.$1, lat: c.at.$2),
                zoom: c.zoom,
                bearing: c.bearing,
                pitch: c.pitch,
              ),
              maxZoom: 21,
              maxPitch: const ml.PitchLimit.fixed(68),
              padding: cover,
              // Once somebody saw the map, a sheet slides over it and nothing jumps.
              paddingKeep: _seen ? ml.PaddingKeep.picture : ml.PaddingKeep.center,
              loadColor: colourOf(wish.look.land),
              gestures: widget.gestures ? const ml.MapGestures() : const ml.MapGestures.none(),
              fallbackFonts: mapFonts,
            ),
            onMapCreated: hands.attach,
            onStyleLoaded: (s) {
              hands.styleIs(s);
            },
            resolveStyleImage: Signs.resolve,
            onCameraMoveStart: (e) {
              hands.byHand.value = e.reason == ml.CameraChangeReason.gesture;
              if (hands.byHand.value) _seen = true;
              if (hands.byHand.value && hands.follow.value != Follow.off) hands.follow.value = Follow.off;
            },
            onCameraMove: (e) => _moved(e.camera),
            onCameraMoveEnd: (e) {
              _moved(e.camera);
              hands.byHand.value = false;
            },
            onClick: (e) => _tap(e.point, e.screenPoint),
            onLongClick: (e) => _tap(e.point, e.screenPoint, long: true),
            onSecondaryClick: (e) => _tap(e.point, e.screenPoint, long: true),
            onRenderFrame: Frames.on
                ? (e) => Frames.drew(
                    (e.stats?.encodingTime.inMicroseconds ?? 0) / 1000 +
                        (e.stats?.renderingTime.inMicroseconds ?? 0) / 1000,
                    e.stats?.drawCalls ?? 0,
                  )
                : null,
            onError: (e) => Log.say('map', e.kind.name),
            children: [if (!widget.still) MeOnMap(hands: hands)],
          ),
        ),
      ),
    );
  }
}

/// Noto for the scripts that our own letters (`assets/letters`) do not have.
const mapFonts = [
  ml.FontFace.asset(
    'assets/fonts/NotoSansDevanagari-Regular.ttf',
    unicodeRange: ['U+0900-097F', 'U+A8E0-A8FF', 'U+1CD0-1CFF'],
  ),
  ml.FontFace.asset('assets/fonts/NotoSansBengali-Regular.ttf', unicodeRange: ['U+0980-09FF']),
  ml.FontFace.asset('assets/fonts/NotoSansGurmukhi-Regular.ttf', unicodeRange: ['U+0A00-0A7F']),
  ml.FontFace.asset('assets/fonts/NotoSansGujarati-Regular.ttf', unicodeRange: ['U+0A80-0AFF']),
  ml.FontFace.asset('assets/fonts/NotoSansOriya-Regular.ttf', unicodeRange: ['U+0B00-0B7F']),
  ml.FontFace.asset('assets/fonts/NotoSansTamil-Regular.ttf', unicodeRange: ['U+0B80-0BFF']),
  ml.FontFace.asset('assets/fonts/NotoSansTelugu-Regular.ttf', unicodeRange: ['U+0C00-0C7F']),
  ml.FontFace.asset('assets/fonts/NotoSansKannada-Regular.ttf', unicodeRange: ['U+0C80-0CFF']),
  ml.FontFace.asset('assets/fonts/NotoSansMalayalam-Regular.ttf', unicodeRange: ['U+0D00-0D7F']),
  ml.FontFace.asset('assets/fonts/NotoSansSinhala-Regular.ttf', unicodeRange: ['U+0D80-0DFF']),
  ml.FontFace.asset('assets/fonts/NotoSansThai-Regular.ttf', unicodeRange: ['U+0E00-0E7F']),
  ml.FontFace.asset('assets/fonts/NotoSansLao-Regular.ttf', unicodeRange: ['U+0E80-0EFF']),
  ml.FontFace.asset('assets/fonts/NotoSansMyanmar-Regular.ttf', unicodeRange: ['U+1000-109F']),
  ml.FontFace.asset('assets/fonts/NotoSansGeorgian-Regular.ttf', unicodeRange: ['U+10A0-10FF']),
  ml.FontFace.asset('assets/fonts/NotoSansEthiopic-Regular.ttf', unicodeRange: ['U+1200-139F']),
  ml.FontFace.asset('assets/fonts/NotoSansKhmer-Regular.ttf', unicodeRange: ['U+1780-17FF']),
  ml.FontFace.asset('assets/fonts/NotoSansArmenian-Regular.ttf', unicodeRange: ['U+0530-058F']),
  ml.FontFace.asset('assets/fonts/NotoSansHebrew-Regular.ttf', unicodeRange: ['U+0590-05FF']),
  ml.FontFace.asset(
    'assets/fonts/NotoSansArabic-Regular.ttf',
    unicodeRange: ['U+0600-06FF', 'U+0750-077F', 'U+08A0-08FF', 'U+FB50-FDFF', 'U+FE70-FEFF'],
  ),
  ml.FontFace.asset('assets/fonts/NotoSans-Regular.ttf', unicodeRange: ['U+0250-052F', 'U+1F00-1FFF']),
];
