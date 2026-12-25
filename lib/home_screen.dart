import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import 'core/bridge/api/route.dart';
import 'core/clock.dart';
import 'core/entries.dart';
import 'core/folder.dart';
import 'core/lists.dart';
import 'core/location.dart';
import 'core/log.dart';
import 'core/page.dart';
import 'core/parked.dart';
import 'core/point.dart';
import 'core/quiet.dart';
import 'core/rust.dart';
import 'core/settings.dart';
import 'core/sheet/map_page.dart';
import 'core/spot.dart';
import 'core/words/amounts.dart';
import 'core/words/words.dart';
import 'core/yours.dart';
import 'diary/diary.dart';
import 'diary/lock.dart';
import 'map/kinds.dart';
import 'map/looks/kind_colours.dart';
import 'map/looks/look.dart';
import 'map/ui/place_row.dart';
import 'trips/trip.dart';
import 'world/drawing.dart';
import 'world/ways.dart';

/// A row of a widget on the home screen of the phone. [link] opens when it is tapped.
typedef GlanceRow = ({String title, String under, String link});

/// The link that opens a place in yfgo.
String placeLink(Spot s) {
  final at = '${s.at.$2.toStringAsFixed(6)},${s.at.$1.toStringAsFixed(6)}';
  return 'geo:$at?q=$at(${Uri.encodeComponent(s.title.replaceAll(RegExp('[()]'), ' ').trim())})';
}

/// What is worth a glance now: the way home or to work, the car, the next place of a trip, and the day so far.
Future<List<GlanceRow>> glanceRows(ProviderContainer box) async {
  final out = <GlanceRow>[], a = box.read(amountsProvider), me = box.read(meProvider).at;
  for (final (role, name) in [('home', w('Home')), ('work', w('Work'))]) {
    final to = box.read(roleProvider(role))?.spot;
    if (to == null || me == null || metresBetween(me, to.at) < 400) continue;
    var under = a.way(metresBetween(me, to.at));
    try {
      final way =
          (await box
                  .read(wayFinderProvider)
                  .find(WayAsk(stops: [me, to.at], by: YfBy.car, most: 1), YfStop())
                  .timeout(const Duration(seconds: 5)))
              .firstOrNull;
      if (way != null) {
        under = w('{t} by car, as of {hour}', {'t': a.time(way.seconds), 'hour': a.hour(Clock.unix)});
      }
    } on Object {
      // Without streets the distance has to do.
    }
    out.add((title: name, under: under, link: 'yfgo://$role'));
  }
  if (box.read(parkedProvider) case final car?) {
    final under = [car.floor, car.note].where((x) => x.isNotEmpty).join(', ');
    out.add((
      title: w('My car'),
      under: under.isNotEmpty ? under : w('Parked at {hour}', {'hour': a.hour(car.when)}),
      link: 'yfgo://parked',
    ));
  }
  for (final t in box.read(tripsProvider)) {
    final day = t.today;
    if (day == null) continue;
    final stops = [
      for (final s in box.read(tripStops(t.id)))
        if (s.day == day) s,
    ]..sort((a, b) => a.at.compareTo(b.at));
    if (stops.isEmpty) continue;
    final next = stops.where((s) => me == null || metresBetween(me, s.spot.at) > 150).firstOrNull ?? stops.last;
    out.add((
      title: next.spot.title,
      under: w('{trip}, day {n}', {'trip': t.name, 'n': day + 1}),
      link: placeLink(next.spot),
    ));
  }
  final s = box.read(settingsProvider.notifier);
  if (s.get(diaryOn) && !s.get(leaveNoTrace) && box.read(diaryLockProvider)) {
    final d = await box.read(diaryDayProvider(dayOf(Clock.unix)).future);
    if (d.metres > 0) {
      out.add((
        title: w('Today'),
        under: w('{way}, {walk} of it on foot', {'way': a.way(d.metres), 'walk': a.way(d.walked)}),
        link: 'yfgo://diary',
      ));
    }
  }
  return out;
}

/// The first list with places in it, or all saved places.
(String, List<GlanceRow>) listRows(List<PlaceList> lists, List<YourPlace> all, Point? me, Amounts a) {
  GlanceRow row(YourPlace y) => (
    title: y.own.isNotEmpty ? y.own : y.spot.title,
    under: [Kinds.of(y.spot.kind).title, if (me != null) a.way(metresBetween(me, y.spot.at))].join(', '),
    link: placeLink(y.spot),
  );
  for (final l in lists) {
    final some = placesOf(l, all, me, groupOf: (k) => Kinds.of(k).group);
    if (some.isNotEmpty) return (l.name, [for (final y in some.take(6)) row(y)]);
  }
  final near = [...all];
  if (me != null) near.sort((x, y) => metresBetween(me, x.spot.at).compareTo(metresBetween(me, y.spot.at)));
  return (w('Saved'), [for (final y in near.take(6)) row(y)]);
}

/// A small map of where the person is, drawn from what the device has.
Future<File?> glanceMap(Point me, {required bool dark}) async {
  const wide = 720.0, high = 480.0;
  try {
    final d = await Drawing.bring(me, 900, wide / high), look = Look.of(dark ? 'Night' : 'Calm');
    final rec = ui.PictureRecorder(), c = Canvas(rec);
    c
      ..save()
      ..scale(wide);
    d.paint(c, look);
    c.restore();
    final at = d.at(me) * wide;
    c
      ..drawCircle(at, 20, Paint()..color = colourOf(look.halo))
      ..drawCircle(at, 14, Paint()..color = colourOf(look.text));
    final t = TextPainter(
      text: TextSpan(
        text: credit,
        style: YfType.small.copyWith(fontSize: 18, color: colourOf(look.text)),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    t.paint(c, Offset(wide - t.width - 16, high - t.height - 12));
    t.dispose();
    final i = await rec.endRecording().toImage(wide.round(), high.round());
    final b = (await i.toByteData(format: ui.ImageByteFormat.png))!;
    i.dispose();
    // A new name each time, because the phone keeps pictures by their name.
    final folder = Folder.folder('glance');
    for (final f in folder.listSync()) {
      f.deleteSync();
    }
    final f = File('${folder.path}/${Clock.unix}.png');
    await Folder.write(f, b.buffer.asUint8List());
    return f;
  } on Object catch (e) {
    Log.say('glance', '${e.runtimeType}');
    return null;
  }
}

/// Keeps the widgets of the home screen true: when yfgo goes to the back, they get what it knows.
class HomeScreen {
  HomeScreen(this._box);
  final ProviderContainer _box;
  AppLifecycleListener? _life;
  bool _busy = false;
  static bool get can => Platform.isAndroid;
  static const names = ['SearchGlance', 'NowGlance', 'ListGlance', 'MapGlance'];

  void start() {
    if (!can) return;
    watch(_box);
    _life ??= AppLifecycleListener(onHide: () => unawaited(tell()));
  }

  /// What the widgets show has to be known when the app goes to the back: by then there is no time to load it.
  static void watch(ProviderContainer box) => box
    ..listen(yourPlacesProvider, (_, _) {})
    ..listen(listsProvider, (_, _) {})
    ..listen(tripsProvider, (_, _) {});

  Future<void> tell() async {
    if (!can || _busy) return;
    _busy = true;
    try {
      final all = await HomeWidget.getInstalledWidgets();
      if (all.isEmpty) return;
      final me = _box.read(meProvider).at;
      final (name, list) = listRows(
        _box.read(listsProvider),
        _box.read(yourPlacesProvider),
        me,
        _box.read(amountsProvider),
      );
      await HomeWidget.saveWidgetData(
        'now',
        _json(w('Now'), await glanceRows(_box), w('Set home in yfgo to see the way there')),
      );
      await HomeWidget.saveWidgetData('list', _json(name, list, w('Places you save come here')));
      await HomeWidget.saveWidgetData('hint', w('Where to?'));
      if (me != null && all.any((x) => (x.androidClassName ?? '').endsWith('MapGlance'))) {
        final f = await glanceMap(me, dark: _dark);
        if (f != null) await HomeWidget.saveWidgetData('map', f.path, deleteFile: false);
      }
      for (final n in names) {
        await HomeWidget.updateWidget(qualifiedAndroidName: 'io.github.qap1.yfgo.$n');
      }
    } on Object catch (e) {
      Log.say('glance', '${e.runtimeType}');
    } finally {
      _busy = false;
    }
  }

  static String _json(String title, List<GlanceRow> rows, String none) => jsonEncode({
    'title': title,
    'none': none,
    'rows': [
      for (final r in rows) {'t': r.title, 'u': r.under, 'l': r.link},
    ],
  });
}

/// Whether the phone is dark now.
bool get _dark => ui.PlatformDispatcher.instance.platformBrightness == ui.Brightness.dark;

/// Which widgets there are, and one tap that puts one on the home screen.
class WidgetsPage extends StatelessWidget {
  const WidgetsPage({super.key});

  @override
  Widget build(BuildContext context) => MapPage(
    head: PageTop(w('Widgets')),
    children: [
      RowsCard([
        for (final (i, (icon, name, about)) in [
          (Ph.magnifyingGlass, w('Search'), w('Where to, home, your car and what leaves near you')),
          (Ph.clock, w('Now'), w('The way home, your car, the next place of a trip, the day so far')),
          (Ph.bookmarkSimple, w('A list'), w('The places of your first list')),
          (Ph.mapTrifold, w('Map'), w('Where you were last')),
        ].indexed)
          PlainRow(
            lead: YfBadge(icon),
            title: PlainRow.titleText(context, name),
            under: PlainRow.underText(context, about),
            trailing: YfIconButton(
              icon: Ph.plus,
              label: w('Put {name} on the home screen', {'name': name}),
              onTap: () => _put(context, HomeScreen.names[i]),
            ),
          ),
      ]),
      Text(
        w('They are drawn when you leave yfgo, and never go online by themselves.'),
        style: YfType.caption.copyWith(color: context.yf.inkSoft),
      ),
    ],
  );

  Future<void> _put(BuildContext context, String name) async {
    try {
      if (await HomeWidget.isRequestPinWidgetSupported() ?? false) {
        return await HomeWidget.requestPinWidget(qualifiedAndroidName: 'io.github.qap1.yfgo.$name');
      }
    } on Object catch (e) {
      Log.say('glance', '${e.runtimeType}');
    }
    if (context.mounted) {
      showYfToast(context, w('Hold an empty place of the home screen, then choose Widgets and yfgo.'));
    }
  }
}

final homeScreenPart = PartOfApp(
  start: (ref) => HomeScreen(ProviderScope.containerOf(ref.context, listen: false)).start(),
  routes: [if (HomeScreen.can) yfRoute('/widgets', (context, s) => const WidgetsPage())],
  entries: [
    if (HomeScreen.can)
      const Entry(
        'Widgets',
        Ph.squaresFour,
        '/widgets',
        words: 'widget home screen launcher',
        kind: EntryKind.setting,
        features: ['system-1'],
        order: 30,
      ),
  ],
);
