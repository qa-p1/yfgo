import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/lists.dart';
import '../core/location.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../place/place.dart';
import '../search/search.dart';

/// Which list the page shows: `all`, `want`, `been`, or the id of one.
final shownList = NotifierProvider<ShownList, String>(ShownList.new);

class ShownList extends Notifier<String> {
  @override
  String build() => 'all';
  void now(String id) => state = id;
}

/// The colour square with the sign of a list.
class ListFace extends StatelessWidget {
  const ListFace(this.list, {super.key, this.size = YfSize.badge});
  final PlaceList list;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: list.swatch.color, borderRadius: BorderRadius.circular(size * 0.35)),
    child: Icon(list.face, size: size * 0.5, color: list.swatch.on),
  );
}

/// How a place of the person is told: stars, the note, or that they were there.
String? saidOf(YourPlace y) {
  final l = [
    if (y.rating > 0) wn(y.rating, '{n} star from you', '{n} stars from you'),
    if (y.note.isNotEmpty) '“${y.note.split('\n').first}”',
    if (y.rating == 0 && y.note.isEmpty && y.been) w('You were here'),
  ];
  return l.isEmpty ? null : l.join(', ');
}

/// "Saved": all that the person kept, in lists with a face, on the map and below it.
class SavedPage extends ConsumerStatefulWidget {
  const SavedPage({super.key});
  @override
  ConsumerState<SavedPage> createState() => _SavedPageState();
}

class _SavedPageState extends ConsumerState<SavedPage> with OnMap {
  List<YourPlace> _shown = const [];
  String _seen = '';

  List<YourPlace> _of(String id, List<PlaceList> lists) {
    final all = ref.watch(yourPlacesProvider), me = ref.watch(meProvider.select((m) => m.at));
    final list = lists.where((l) => l.id == id).firstOrNull;
    if (list != null) return placesOf(list, all, me, groupOf: (k) => Kinds.of(k).group);
    final some = switch (id) {
      'been' => all.where((y) => y.been),
      'want' => all.where((y) => y.saved && !y.been),
      _ => all.where((y) => y.saved || y.role.isNotEmpty || y.lists.isNotEmpty),
    };
    // What was changed last is what one looks for.
    return some.toList()..sort((a, b) => b.row.changed.compareTo(a.row.changed));
  }

  @override
  void drawOnMap() {
    showSpots(hands, [for (final y in _shown) y.spot], pins: 24);
    if (_shown.isNotEmpty) hands.fit([for (final y in _shown.take(60)) y.spot.at], most: 15.5);
  }

  @override
  Widget build(BuildContext context) {
    final lists = ref.watch(listsProvider), have = {'all', 'want', 'been', for (final l in lists) l.id};
    var id = ref.watch(shownList);
    if (!have.contains(id)) id = 'all';
    final list = lists.where((l) => l.id == id).firstOrNull, places = _of(id, lists);
    final key = '$id ${places.map((y) => y.id).join(',')}';
    if (key != _seen) {
      _seen = key;
      _shown = places;
      WidgetsBinding.instance.addPostFrameCallback((_) => redraw());
    }
    final me = ref.watch(meProvider.select((m) => m.at)), p = context.yf;
    void show(String to) => ref.read(shownList.notifier).now(to);
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          PageTop(
            w('Saved places'),
            back: false,
            actions: [YfIconButton(icon: Ph.plus, label: w('New list'), onTap: () => context.push('/saved/list'))],
          ),
          YfChips<String>(
            scroll: true,
            value: id,
            choices: [
              YfChoice('all', w('All')),
              YfChoice('want', w('Want to go')),
              YfChoice('been', w('Been there')),
              for (final l in lists) YfChoice(l.id, l.name, icon: l.face),
            ],
            onChanged: show,
          ),
        ],
      ),
      children: [
        if (list != null)
          RowsCard([
            PlainRow(
              lead: ListFace(list),
              title: PlainRow.titleText(context, list.name),
              under: PlainRow.underText(
                context,
                [
                  if (list.ask.isEmpty) wn(places.length, '{n} place', '{n} places'),
                  if (list.smart) w('It fills itself'),
                  if (list.shared.isNotEmpty) w('Shared with friends'),
                  if (list.note.isNotEmpty) list.note,
                ].join(', '),
                lines: 3,
              ),
              trailing: Icon(Ph.pencilSimple, size: 18, color: p.inkSoft),
              onTap: () => context.push('/saved/list', extra: list.id),
              label: w('Change {name}', {'name': list.name}),
            ),
          ]),
        if (list != null && list.ask.isNotEmpty)
          YfPrimaryButton(
            label: w('Search “{words}”', {'words': list.ask}),
            icon: Ph.magnifyingGlass,
            onTap: () => Search.ask(context, list.ask),
          )
        else if (places.isEmpty)
          CalmCard(
            switch (id) {
              'been' => w('No place here yet.'),
              _ when list?.smart ?? false => w('None of your places fits yet.'),
              _ => w('Nothing here yet.'),
            },
            icon: Ph.bookmarkSimple,
            detail: switch (id) {
              'been' => w('Say on a place that you were there, and it stands here with your stars.'),
              _ when list?.smart ?? false => w('As soon as one does, it is here by itself.'),
              _ when list != null => w('Open a place, save it, and choose this list.'),
              _ => w('The ribbon on a place saves it.'),
            },
            action: w('Find a place'),
            onAction: () => Search.ask(context),
          )
        else
          RowsCard([
            for (final y in places)
              PlaceRow(
                y.spot,
                key: ValueKey(y.id),
                title: switch (y.role) {
                  'home' when y.own.isEmpty => w('Home'),
                  'work' when y.own.isEmpty => w('Work'),
                  _ => y.title,
                },
                metres: metresFrom(me, y.spot.at),
                said: saidOf(y),
                onTap: () => Place.open(context, y.spot),
                onHold: () => context.push('/saved/choose', extra: y.spot),
              ),
          ]),
        YfSection(w('Your own')),
        YfCard.rows([
          YfRow(
            icon: Ph.house,
            title: w('Home, work and more'),
            detail: w('Each with the time you go there'),
            onTap: () => context.push('/saved/homes'),
          ),
          for (final (route, icon, title, detail) in [
            ('/sketch', Ph.scribble, w('Draw on the map'), w('Lines, areas and words, kept as a layer')),
            ('/remind', Ph.bell, w('Remind me at a place'), w('“When I pass a pharmacy”')),
            (
              '/import',
              Ph.downloadSimple,
              w('Bring places from another app'),
              w('Google, Apple, Organic Maps, OsmAnd, Maps.me'),
            ),
            ('/saved/export', Ph.export, w('Save them as a file'), 'GPX, KML, GeoJSON'),
            ('/saved/bin', Ph.arrowCounterClockwise, w('Bring something back'), w('Everything of the last 30 days')),
          ])
            if (hasPage(ref, route)) YfRow(icon: icon, title: title, detail: detail, onTap: () => context.push(route)),
        ]),
      ],
    );
  }
}
