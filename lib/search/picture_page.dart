import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/location.dart';
import '../core/picture_words.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../directions/directions.dart';
import '../map/geo.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../place/place.dart';
import '../world/area_online.dart';
import 'finder.dart';
import 'picture.dart';

/// "A picture becomes a place": a screenshot of a chat, a flyer, an address. The words are read on the device.
class PicturePage extends ConsumerStatefulWidget {
  const PicturePage({super.key, this.path, this.text = ''});

  /// A picture that another app shared.
  final String? path;
  final String text;
  @override
  ConsumerState<PicturePage> createState() => _PicturePageState();
}

class _PicturePageState extends ConsumerState<PicturePage> with OnMap {
  late final _text = TextEditingController(text: widget.text);
  late String? _path = widget.path;
  late final Finder _finder;
  FoundInText? _found;
  AppFailure? _failure;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _finder = Finder(ProviderScope.containerOf(context, listen: false), pick: true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_path != null) {
        _read(_path!);
      } else if (widget.text.isNotEmpty) {
        _look();
      }
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _finder.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    try {
      final r = await FilePicker.pickFiles(type: FileType.image);
      final p = r.firstOrNull?.path;
      if (p != null && mounted) await _read(p);
    } on Object catch (e) {
      if (mounted) setState(() => _failure = AppFailure.of(e));
    }
  }

  Future<void> _read(String path) async {
    setState(() {
      _path = path;
      _busy = true;
      _failure = null;
      _found = null;
    });
    try {
      final t = await wordsIn(path);
      if (!mounted) return;
      _text.text = t;
      if (t.isEmpty) {
        setState(() {
          _busy = false;
          _failure = AppFailure('no-words', w('There are no words in this picture that yfgo can read.'));
        });
        return;
      }
      await _look();
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _failure = AppFailure.of(e);
        });
      }
    }
  }

  Future<void> _look() async {
    if (_text.text.trim().isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _busy = true);
    try {
      final near = ref.read(meProvider).at ?? hands.middle;
      var f = const FoundInText([]);
      for (final whole in const [false, true]) {
        final index = await ref.read(areaOnlineProvider).best(near, whole: whole);
        if (!mounted) return;
        if (index != null) f = await findInText(_text.text, index, near, (words) => _finder.askFor(words));
        if (!mounted) return;
        if (f.places.isNotEmpty) break;
      }
      setState(() {
        _found = f;
        _failure = null;
      });
      redraw();
      if (f.places.isNotEmpty) aim(() => hands.fly(f.places.first.at, zoom: 16).ignore());
    } on Object catch (e) {
      if (mounted) setState(() => _failure = AppFailure.of(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  void drawOnMap() => showSpots(hands, _found?.places ?? const []);

  @override
  Widget build(BuildContext context) {
    final f = _found, me = ref.watch(meProvider.select((m) => m.at)), a = ref.watch(amountsProvider);
    return MapPage(
      head: PageTop(w('A picture becomes a place')),
      children: [
        if (_path != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(YfRadii.card),
            child: Image.file(
              File(_path!),
              height: 170,
              width: double.infinity,
              fit: BoxFit.cover,
              semanticLabel: w('Your picture'),
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        if (_path == null)
          YfPrimaryButton(label: w('Choose a picture'), icon: Ph.image, onTap: _choose)
        else
          YfQuietButton(label: w('Another picture'), icon: Ph.image, onPage: true, onTap: _choose),
        if (_busy) const RowsComing(rows: 2),
        if (_failure != null) CalmCard(_failure!.say, icon: Ph.info),
        if (!_busy && f != null && f.places.isEmpty)
          CalmCard(
            w('No place that is saved here has these words.'),
            icon: Ph.magnifyingGlass,
            detail: w('Change the words below, or take only the name.'),
          ),
        if (!_busy && f != null && f.places.isNotEmpty) ...[
          RowsCard([
            for (final s in f.places)
              PlaceRow(
                s,
                metres: me == null ? null : metresBetween(me, s.at),
                said: s == f.places.first && f.hour != null ? w('At {t}, it says', {'t': f.hour!}) : null,
                onTap: () => Place.open(context, s),
              ),
          ]),
          YfPrimaryButton(
            label: w('Take me there'),
            icon: Ph.navigationArrow,
            trailing: me == null ? null : a.way(metresBetween(me, f.places.first.at)),
            onTap: () => Directions.open(context, f.places.first),
          ),
        ],
        if (_path != null || _text.text.isNotEmpty || _failure != null) ...[
          YfField(controller: _text, onPage: true, hint: w('The words in the picture'), lines: 4),
          YfQuietButton(label: w('Look for these words'), icon: Ph.magnifyingGlass, onPage: true, onTap: _look),
        ],
        PlainRow.underText(context, w('The picture is read on this device and goes nowhere.')),
      ],
    );
  }
}
