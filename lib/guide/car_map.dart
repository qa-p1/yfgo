import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/folder.dart';
import '../core/point.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/ui/colours.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/kinds.dart';
import '../map/yf_map.dart';
import '../world/pieces.dart';
import '../world/regions.dart';
import 'parts.dart';

/// The map on the screen of the car. The system runs it as an app of its own in the same process, without a page and without
/// any part that knows the person: it reads the settings and the saved regions, and draws what `car_link.dart` sends.
@pragma('vm:entry-point')
Future<void> carMap(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (args.isNotEmpty) Folder.root = Directory(args.first);
  await Folder.open();
  await Settings.open();
  await Future.wait([Core.open(), Kinds.open(), Regions.open()]);
  final own = Settings.early(languageSetting);
  await Words.use(own == 'system' ? WidgetsBinding.instance.platformDispatcher.locale.languageCode : own);
  runApp(ProviderScope(retry: (_, _) => null, child: const CarMapApp()));
}

class CarMapApp extends ConsumerStatefulWidget {
  const CarMapApp({super.key});
  static const channel = MethodChannel('yfgo/car-map');
  @override
  ConsumerState<CarMapApp> createState() => CarMapState();
}

class CarMapState extends ConsumerState<CarMapApp> {
  final MapHands hands = MapHands();

  /// What the bars of the car leave free, as parts of the whole: left, top, right, bottom.
  List<double> _free = const [0, 0, 0, 0];
  Map<Object?, Object?> _view = const {};
  double _closer = 0;
  int _version = -2;

  @override
  void initState() {
    super.initState();
    CarMapApp.channel.setMethodCallHandler(_heard);
    CarMapApp.channel.invokeMethod<void>('ready').ignore();
  }

  @override
  void dispose() {
    CarMapApp.channel.setMethodCallHandler(null);
    hands.dispose();
    super.dispose();
  }

  Future<void> _heard(MethodCall c) async {
    if (!mounted) return;
    switch (c.method) {
      case 'view':
        setState(() => _view = c.arguments as Map);
        _draw();
      case 'free':
        setState(() => _free = [for (final x in c.arguments as List) (x as num).toDouble()]);
      case 'closer':
        _closer = (_closer + (c.arguments as num)).clamp(-5, 3);
        _draw();
    }
  }

  static List<Point> _line(Object? l) => [
    if (l is List)
      for (var i = 0; i + 1 < l.length; i += 2) ((l[i] as num).toDouble(), (l[i + 1] as num).toDouble()),
  ];

  double _n(String k) => (_view[k] as num? ?? 0).toDouble();

  void _draw() {
    final at = _line(_view['at']).firstOrNull;
    if (at == null) return;
    final on = _view['on'] == true, version = on ? (_view['version'] as num).toInt() : -1;
    if (version != _version || _view['far'] != null) {
      _version = version;
      final far = _line(_view['far']);
      hands
        ..put(
          'lines',
          collection([
            if (far.length > 1) lineOf(far, {'c': '${_view['accent']}', 'w': 6}),
          ]),
        )
        ..mark([for (final p in _line(_view['end'])) Pin(p, icon: 'flag', id: 'to', order: 9)]);
    }
    final near = _line(_view['near']);
    hands
      ..put('route', collection([if (near.length > 1) lineOf(near, const {})]))
      ..glide(at, zoom: _n('zoom') + _closer, bearing: _n('turn'), pitch: _n('tilt'), time: 1000, pictures: 30);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(mapPiecesProvider);
    ref.watch(engineProvider);
    final dark = coloursOf(ref.watch(setting(colourSetting))).$2;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: yfTheme(dark),
      home: LayoutBuilder(
        builder: (context, box) {
          final free = EdgeInsets.fromLTRB(
            _free[0] * box.maxWidth,
            _free[1] * box.maxHeight,
            _free[2] * box.maxWidth,
            _free[3] * box.maxHeight,
          );
          // You are in the lower half of what is free, so that more of the way ahead is seen.
          final top = free.top + (box.maxHeight - free.vertical) * 0.3;
          final cover = EdgeInsets.fromLTRB(free.left, top, free.right, free.bottom);
          if (hands.covered.value != cover) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              hands.covered.value = cover;
              _draw();
            });
          }
          return Stack(
            children: [
              Positioned.fill(child: YfMap(hands: hands, still: true, gestures: false)),
              if (_view['at'] != null)
                Positioned(
                  left: free.left + (box.maxWidth - free.horizontal) / 2 - 27,
                  top: (top + box.maxHeight - free.bottom) / 2 - 27,
                  child: MeSign(tilt: _n('tilt'), pale: _view['guessed'] == true),
                ),
            ],
          );
        },
      ),
    );
  }
}
