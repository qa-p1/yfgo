import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/db/db.dart';
import '../core/lines.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../map/geo.dart';
import '../map/layers/layer.dart';
import '../map/looks/inks.dart';
import '../map/style.dart' show hex;

enum SketchWhat { line, area, words }

/// Something the person drew. One row of `Table.shapes` with `is: sketch`.
@immutable
class Sketch {
  const Sketch({required this.what, required this.line, this.id = '', this.colour = YfSwatch.brick, this.text = ''});
  factory Sketch.of(Row r) => Sketch(
    id: r.id,
    what: SketchWhat.values.asNameMap()['${r['what']}'] ?? SketchWhat.line,
    line: unpackLine('${r['line'] ?? ''}'),
    colour: YfSwatch.values.asNameMap()['${r['colour']}'] ?? YfSwatch.brick,
    text: '${r['text'] ?? ''}',
  );
  final String id, text;
  final SketchWhat what;
  final List<Point> line;
  final YfSwatch colour;

  Map<String, Object?> toRow() => {
    'is': 'sketch',
    'what': what.name,
    'line': packLine(line),
    'colour': colour.name,
    if (text.isNotEmpty) 'text': text,
  };
}

final _rows = StreamProvider<List<Row>>((ref) => ref.watch(dbProvider).watch(Table.shapes));
final sketchesProvider = Provider<List<Sketch>>(
  (ref) => [
    for (final r in ref.watch(_rows).value ?? const <Row>[])
      if (r['is'] == 'sketch' && r['line'] is String) Sketch.of(r),
  ],
);

final sketchBook = Provider<SketchBook>(SketchBook.new);

class SketchBook {
  SketchBook(this._ref);
  final Ref _ref;

  Future<String> keep(Sketch s) async {
    final at = s.line.first;
    final id = await _ref
        .read(dbProvider)
        .put(Table.shapes, s.toRow(), id: s.id.isEmpty ? null : s.id, lon: at.$1, lat: at.$2);
    // Whoever draws wants to see it, also after the page is closed.
    final set = _ref.read(settingsProvider.notifier), on = set.get(layersOn);
    if (!on.contains(sketchLayer.id)) set.put(layersOn, [...on, sketchLayer.id]);
    return id;
  }

  Future<void> drop(String id) => _ref.read(dbProvider).remove(Table.shapes, id);
}

/// What is drawn, for the map.
Map<String, Object?> sketchesAsMap(List<Sketch> l) => collection([
  for (final s in l)
    if (s.line.isNotEmpty)
      switch (s.what) {
        SketchWhat.area when s.line.length > 2 => shapeOf(
          [
            [...s.line, s.line.first],
          ],
          {'c': hex(s.colour.color), 't': s.text},
        ),
        SketchWhat.words => pointAt(s.line.first, {'c': hex(s.colour.color), 't': s.text}),
        _ => lineOf(s.line, {'c': hex(s.colour.color), 't': s.text}),
      },
]);

final sketchLayer = MapLayer(
  id: 'sketch',
  title: 'Your drawings',
  icon: Ph.scribble,
  words: 'draw lines areas words own layer annotate',
  order: 60,
  sources: {
    'sketch': {'type': 'geojson', 'data': collection(const [])},
  },
  layers: (_) => [
    {
      'id': 'sketch-area',
      'type': 'fill',
      'source': 'sketch',
      'filter': [
        '==',
        ['geometry-type'],
        'Polygon',
      ],
      'paint': {
        'fill-color': ['get', 'c'],
        'fill-opacity': 0.22,
      },
    },
    {
      'id': 'sketch-line',
      'type': 'line',
      'source': 'sketch',
      'layout': {'line-cap': 'round', 'line-join': 'round'},
      'paint': {
        'line-color': ['get', 'c'],
        'line-width': 4.5,
      },
    },
    {
      'id': 'sketch-words',
      'type': 'symbol',
      'source': 'sketch',
      'layout': {
        'text-field': ['get', 't'],
        'text-font': ['Bricolage'],
        'text-size': 15,
        'text-allow-overlap': true,
      },
      'paint': {'text-color': Inks.words, 'text-halo-color': Inks.wordsHalo, 'text-halo-width': 2},
    },
  ],
  start: (ref, hands) {
    // The source is there a moment after this.
    var on = true;
    final heard = ref.listen(sketchesProvider, (_, l) => on ? hands.put('sketch', sketchesAsMap(l)) : null);
    scheduleMicrotask(() => on ? hands.put('sketch', sketchesAsMap(heard.read())) : null);
    return () {
      on = false;
      heard.close();
    };
  },
);
