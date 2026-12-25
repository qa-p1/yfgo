import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/lists.dart';
import '../core/open.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/ui/place_row.dart';
import '../search/search.dart';
import 'import.dart';

/// How each app gives its places away.
const _apps = [
  (
    'Google Maps',
    'Open takeout.google.com, choose “Saved” and “Maps (your places)”, and load the file when Google sends the link. Open the ZIP here as it is.',
  ),
  ('Organic Maps and Maps.me', 'Bookmarks, the three dots, Export all. Choose the KMZ file here.'),
  ('OsmAnd', 'My places, Favourites, Share. Choose the GPX file here.'),
  (
    'Apple Maps',
    'Apple has no button for all of them. Share a place to yfgo, or open the link of one, and save it here.',
  ),
  ('Any other', 'GPX, KML, KMZ, GeoJSON and CSV files work, alone or many in one ZIP.'),
];

/// Brings places, lists, notes and stars from another map app.
class ImportPage extends ConsumerStatefulWidget {
  const ImportPage({super.key, this.path = '', this.name = ''});
  final String path, name;
  @override
  ConsumerState<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends ConsumerState<ImportPage> {
  List<BroughtList> _lists = const [];
  final _off = <String>{};
  bool _reads = false;
  String _open = '';
  int? _done;
  String _says = '';
  List<Brought> _lost = const [];
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    if (widget.path.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _read(widget.path, widget.name) : null);
    }
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }

  Future<void> _choose() async {
    final f = (await fromDevice(context, () => FilePicker.pickFiles(type: FileType.any)))?.firstOrNull;
    if (f?.path != null && mounted) await _read(f!.path!, f.name);
  }

  Future<void> _read(String path, String name) async {
    setState(() {
      _reads = true;
      _says = '';
    });
    try {
      final l = await readBrought(path, name);
      if (!mounted) return;
      if (l.isEmpty) showYfToast(context, w('There are no places in this file.'));
      setState(() => _lists = l);
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    } finally {
      if (mounted) setState(() => _reads = false);
    }
  }

  List<BroughtList> get _chosen => [
    for (final l in _lists)
      if (!_off.contains(l.name)) l,
  ];

  /// A name and where it is about become the real place. With no answer the point near it stays: better than nothing.
  Future<Spot?> _spot(ProviderContainer box, Brought b) async {
    Spot plain(Point at) => Spot(at: at, name: b.name.isEmpty ? b.address : b.name, area: b.address, source: 'you');
    if (b.at case final at? when !b.about || b.name.isEmpty) return plain(at);
    try {
      if (b.at case final at?) {
        final s = await Search.named(box, b.name, at);
        return s == null
            ? plain(at)
            : Spot(at: s.at, name: b.name, kind: s.kind, area: s.area, street: s.street, source: 'you');
      }
      if (b.name.isEmpty && b.address.isEmpty) return null;
      final r = await Search.address(box, [b.name, b.address].where((x) => x.isNotEmpty).join(', '));
      return r.sure ? r.spots.first : null;
    } on Object {
      return b.at == null ? null : plain(b.at!);
    }
  }

  Future<void> _bring() async {
    final box = ProviderScope.containerOf(context, listen: false);
    final lists = _chosen, lost = <Brought>[];
    final make = ref.read(placeLists), yours = ref.read(yourPlaces), known = ref.read(listsProvider);
    setState(() {
      _done = 0;
      _lost = const [];
    });
    var fresh = 0, n = 0;
    try {
      for (final l in lists) {
        final rows = <(Spot, Map<String, Object?>)>[];
        for (final b in l.places) {
          final s = await _spot(box, b);
          // Whoever leaves the page keeps the lists that are done.
          if (_gone || !mounted) return;
          s == null
              ? lost.add(b)
              : rows.add((
                  s,
                  {'saved': true, 'note': b.note, 'rating': b.rating, if (b.role.isNotEmpty) 'role': b.role},
                ));
          if (++n % 5 == 0 || b.about) setState(() => _done = n);
        }
        final whole = _whole(l), old = known.where((x) => x.name == l.name).firstOrNull?.id;
        final id = whole ? null : old ?? await make.make(l.name, icon: 'star');
        fresh += await yours.bring([
          for (final (s, f) in rows)
            (
              s,
              {
                ...f,
                if (id != null) 'lists': [id],
              },
            ),
        ]);
      }
      if (!mounted) return;
      setState(() {
        _lists = const [];
        _lost = lost;
        _says = wn(fresh, 'One place is new here.', '{n} places are new here.');
      });
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    } finally {
      if (mounted) setState(() => _done = null);
    }
  }

  /// The big heap of all saved places and reviews needs no list of its own.
  static bool _whole(BroughtList l) => const {
    'saved places', 'reviews', 'labeled places', 'labelled places', 'my places', 'favorites', 'favourites', //
  }.contains(l.name.toLowerCase());

  @override
  Widget build(BuildContext context) {
    final p = context.yf, all = _chosen.fold(0, (n, l) => n + l.places.length), busy = _done != null;
    final about = _chosen.fold(0, (n, l) => n + l.places.where((b) => b.about || b.at == null).length);
    final off = ref.watch(setting(onlyOffline));
    return MapPage(
      head: PageTop(w('Move in from another app')),
      bottom: _lists.isEmpty
          ? null
          : YfPrimaryButton(
              label: busy ? '$_done / $all' : wn(all, 'Bring one place', 'Bring {n} places'),
              icon: Ph.downloadSimple,
              busy: busy,
              onTap: busy || all == 0 ? null : _bring,
            ),
      children: [
        if (_says.isNotEmpty) ...[
          CalmCard(_says, icon: Ph.check, action: w('Show them'), onAction: () => context.go('/saved')),
          if (_lost.isNotEmpty) ...[
            YfSection(w('Not found')),
            Text(
              w('The file does not say where these are, and no map knows them by this name.'),
              style: YfType.body.copyWith(color: p.inkSoft),
            ),
            RowsCard([
              for (final b in _lost.take(60))
                PlainRow(
                  lead: const YfBadge(Ph.question),
                  title: PlainRow.titleText(context, b.name),
                  under: b.address.isEmpty ? null : PlainRow.underText(context, b.address),
                  onTap: () => Search.ask(context, b.name),
                ),
            ]),
          ],
        ],
        if (_lists.isNotEmpty) ...[
          YfCard.rows([
            for (final l in _lists)
              YfSwitchRow(
                icon: Ph.listBullets,
                title: l.name,
                detail: wn(l.places.length, 'One place', '{n} places'),
                value: !_off.contains(l.name),
                onChanged: busy ? null : (v) => setState(() => v ? _off.remove(l.name) : _off.add(l.name)),
              ),
          ]),
          if (about > 0)
            Text(
              off
                  ? w('Google does not say exactly where {n} of them are. With internet yfgo finds the real spot.', {
                      'n': about,
                    })
                  : w(
                      'Google does not say exactly where {n} of them are. yfgo looks for each by its name, one a second.',
                      {'n': about},
                    ),
              style: YfType.caption.copyWith(color: p.inkSoft),
            ),
        ] else ...[
          YfPrimaryButton(
            label: w('Choose the file'),
            icon: Ph.folderOpen,
            busy: _reads,
            onTap: _reads ? null : _choose,
          ),
          YfSection(w('How to get it')),
          RowsCard([
            for (final (app, how) in _apps)
              PlainRow(
                lead: const YfBadge(Ph.export),
                title: PlainRow.titleText(context, w(app)),
                under: _open == app ? PlainRow.underText(context, w(how), lines: 8) : null,
                trailing: Icon(_open == app ? Ph.caretUp : Ph.caretDown, size: 16, color: p.inkFaint),
                onTap: () => setState(() => _open = _open == app ? '' : app),
              ),
          ]),
          Text(
            w('The file is read on this device. What is here already stays, and nothing comes twice.'),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
        ],
      ],
    );
  }
}
