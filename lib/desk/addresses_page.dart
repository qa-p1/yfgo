import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/lists.dart';
import '../core/open.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../search/search.dart';
import '../world/files.dart';
import 'addresses.dart';

/// A column of addresses becomes places on the map. The ones that are not sure stand first and ask.
class AddressesPage extends ConsumerStatefulWidget {
  const AddressesPage({super.key, this.path = '', this.text = ''});
  final String path, text;
  @override
  ConsumerState<AddressesPage> createState() => _AddressesPageState();
}

class _AddressesPageState extends ConsumerState<AddressesPage> with OnMap {
  final _text = TextEditingController();
  List<AddressLine> _all = const [];
  int _run = 0;
  AddressLine? _open;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (widget.text.isNotEmpty) return _begin(widget.text);
      if (widget.path.isEmpty) return;
      try {
        final f = File(widget.path);
        if (await f.length() > 4000000) throw AppFailure('list-size', w('This list is too long.'));
        final t = utf8.decode(await f.readAsBytes(), allowMalformed: true);
        if (!mounted) return;
        // A list of Google Maps says more than its names.
        if (RegExp(r'^\s*(?:Title|Name),(?:.*,)?URL(?:,|$)', multiLine: true).hasMatch(t)) {
          context.pushReplacement('/import', extra: (widget.path, widget.path.split(RegExp(r'[/\\]')).last));
          return;
        }
        _begin(t).ignore();
      } on Object catch (e) {
        if (mounted) showYfToast(context, AppFailure.of(e).say);
      }
    });
  }

  @override
  void dispose() {
    _run++;
    _text.dispose();
    super.dispose();
  }

  Future<void> _begin(String text) async {
    final run = ++_run, l = readAddresses(text);
    if (l.isEmpty) return showYfToast(context, w('There is no address in it.'));
    FocusScope.of(context).unfocus();
    setState(() => _all = l);
    _show();
    final box = ProviderScope.containerOf(context, listen: false);
    var failed = 0;
    for (final a in l) {
      if (a.looked) continue;
      try {
        final r = await Search.address(box, a.text);
        a
          ..others = r.spots
          ..spot = r.spots.firstOrNull
          ..sure = r.sure && r.spots.isNotEmpty;
        failed = 0;
      } on Object {
        // Without internet the rest is still looked up on the device.
        if (++failed == 3 && mounted && run == _run) showYfToast(context, w('Some can only be found with internet.'));
      }
      a.looked = true;
      if (!mounted || run != _run) return;
      setState(() {});
      redraw();
    }
    _show();
  }

  void _show() {
    redraw();
    final l = [for (final a in _all) ?a.spot?.at];
    if (l.isNotEmpty) unawaited(hands.fit(l, most: 15));
  }

  List<Spot> get _spots => [
    for (final a in _all)
      if (a.spot case final s?) _named(a, s),
  ];
  Spot _named(AddressLine a, Spot s) =>
      a.name.isEmpty ? s : Spot(at: s.at, name: a.name, kind: s.kind, street: s.street, area: s.area, source: s.source);

  @override
  List<String> get overlays => const ['pins', 'dots'];
  @override
  void drawOnMap() => hands.mark([
    for (final (i, a) in _all.indexed)
      if (a.spot case final s?) Pin(s.at, icon: '${i + 1}', id: 'a$i', text: a.sure ? '' : '?', spot: _named(a, s)),
  ]);

  Future<void> _keep() async {
    final l = _spots, lists = ref.read(placeLists);
    final id = await lists.make(w('Addresses'), icon: 'pin');
    for (final s in l) {
      await lists.put(s, id, on: true);
    }
    if (mounted) showYfToast(context, wn(l.length, 'One place is in a new list', '{n} places are in a new list'));
  }

  Future<void> _file() async {
    String q(String t) => '"${t.replaceAll('"', '""')}"';
    final b = StringBuffer('name,address,lat,lon,sure\n');
    for (final a in _all) {
      final s = a.spot;
      b.writeln(
        [
          q(a.name.isEmpty ? s?.title ?? '' : a.name),
          q(a.text),
          s?.at.$2.toStringAsFixed(6) ?? '',
          s?.at.$1.toStringAsFixed(6) ?? '',
          a.sure ? 'yes' : 'no', //
        ].join(','),
      );
    }
    try {
      await shareFile('addresses.csv', utf8.encode(b.toString()));
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
  }

  Future<void> _choose() async {
    final f = await fromDevice(context, chooseFile);
    if (f == null) return;
    try {
      final t = utf8.decode(await File(f.path).readAsBytes(), allowMalformed: true);
      if (mounted) await _begin(t);
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, n = _all.length, looked = _all.where((a) => a.looked).length;
    final unsure = [
      for (final (i, a) in _all.indexed)
        if (a.looked && !a.sure) (i, a),
    ];
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('A list of addresses')),
          Text(
            n == 0
                ? w('Paste a column, one address in a line, or drop a file.')
                : looked < n
                ? w('{n} of {all} looked up', {'n': looked, 'all': n})
                : unsure.isEmpty
                ? wn(n, 'One address found', 'All {n} found')
                : wn(unsure.length, 'One needs a look', '{n} need a look'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
        ],
      ),
      children: [
        if (n == 0) ...[
          YfField(controller: _text, hint: w('12 Janpath, New Delhi'), lines: 7, onChanged: (_) => setState(() {})),
          YfPrimaryButton(
            label: w('Find them'),
            icon: Ph.magnifyingGlass,
            onTap: _text.text.trim().isEmpty ? null : () => _begin(_text.text),
          ),
          YfQuietButton(label: w('Open a file'), icon: Ph.fileCsv, onPage: true, onTap: _choose),
          Text(
            w(
              'A table works too, when its first row says name, address or city. Coordinates in it are taken as they are.',
            ),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
        ] else ...[
          if (looked < n) LinearProgressIndicator(value: looked / n, color: p.accent, backgroundColor: p.raised),
          if (unsure.isNotEmpty) ...[
            YfSection(w('Not sure')),
            RowsCard([for (final (i, a) in unsure) _row(i, a)]),
          ],
          if (_all.any((a) => a.sure)) ...[
            if (unsure.isNotEmpty) YfSection(w('Found')),
            RowsCard([
              for (final (i, a) in _all.indexed)
                if (a.sure) _row(i, a),
            ]),
          ],
          if (looked == n) ...[
            YfPrimaryButton(label: w('Keep as a list'), icon: Ph.bookmarkSimple, onTap: _spots.isEmpty ? null : _keep),
            YfQuietButton(label: w('Save as a table'), icon: Ph.fileCsv, onPage: true, onTap: _file),
            YfQuietButton(
              label: w('Print them'),
              icon: Ph.printer,
              onPage: true,
              onTap: _spots.isEmpty ? null : () => context.push('/print', extra: _spots),
            ),
          ],
          YfQuietButton(
            label: w('Another list'),
            onPage: true,
            onTap: () {
              _run++;
              setState(() => _all = const []);
              redraw();
            },
          ),
        ],
      ],
    );
  }

  Widget _row(int i, AddressLine a) {
    final s = a.spot, open = identical(_open, a);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlainRow(
          lead: YfBadge(s == null ? Ph.question : Kinds.of(s.kind).icon),
          title: PlainRow.titleText(context, '${i + 1}. ${a.name.isEmpty ? a.text : a.name}'),
          under: PlainRow.underText(
            context,
            s == null ? w('Not found. Tap to choose it.') : [s.title, if (s.area.isNotEmpty) s.area].join(', '),
          ),
          onTap: () {
            if (a.sure && s != null) return unawaited(hands.fly(s.at, zoom: 16.5));
            setState(() => _open = open ? null : a);
            if (s != null) unawaited(hands.fly(s.at, zoom: 16.5));
          },
        ),
        if (open && !a.sure) ...[
          for (final o in a.others)
            PlainRow(
              lead: const SizedBox(width: 40),
              title: PlainRow.titleText(context, o.title),
              under: PlainRow.underText(context, [Kinds.of(o.kind).title, if (o.area.isNotEmpty) o.area].join(', ')),
              onTap: () => _take(a, o),
            ),
          PlainRow(
            lead: const SizedBox(width: 40),
            title: PlainRow.titleText(context, w('Choose another place')),
            onTap: () async {
              final o = await Search.pick(context, title: a.text);
              if (o != null && mounted) _take(a, o);
            },
          ),
        ],
      ],
    );
  }

  void _take(AddressLine a, Spot s) {
    setState(() {
      a
        ..spot = s
        ..sure = true;
      _open = null;
    });
    redraw();
  }
}
