import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../core/bridge/api/files.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/open.dart';
import '../core/point.dart';
import '../core/rust.dart';
import 'ways.dart';

/// The six forms with what each is good for.
const fileForms = [
  (YfFileForm.gpx, 'GPX', 'For watches, bikes and other map apps'),
  (YfFileForm.kml, 'KML', 'For Google Earth'),
  (YfFileForm.kmz, 'KMZ', 'The same, packed'),
  (YfFileForm.geoJson, 'GeoJSON', 'For makers of maps'),
  (YfFileForm.tcx, 'TCX', 'For training with Garmin'),
  (YfFileForm.fit, 'FIT', 'For Garmin and other watches'),
];

/// The ends of file names that yfgo opens.
const fileEnds = ['gpx', 'kml', 'kmz', 'geojson', 'json', 'tcx', 'fit'];

YfMark _mark(Point p, String name, double? height) =>
    YfMark(lon: p.$1, lat: p.$2, name: name, text: '', color: '', sign: '', height: height, link: '');

/// A way as a file: the line with its heights, and the target as a mark.
Future<Uint8List> wayFile(Way way, String name, YfFileForm form) async {
  final heights = way.core.heights();
  final layer = await YfLayer.make(
    name: name,
    marks: [_mark(way.line.last, name, heights.isEmpty ? null : heights.last)],
    lines: [
      YfFileLine(
        name: name,
        text: '',
        color: '',
        isPlan: true,
        parts: [
          [
            for (final (i, p) in way.line.indexed)
              YfTrackStep(
                lon: p.$1,
                lat: p.$2,
                height: i < heights.length ? heights[i] : null,
                when: 0,
                heart: 0,
                cadence: 0,
                power: 0,
              ),
          ],
        ],
      ),
    ],
  );
  try {
    return await layer.write(form: form);
  } on YfError catch (e) {
    throw AppFailure.of(e);
  }
}

/// A name that every system takes, with the right end.
String fileName(String name, YfFileForm form) => '${yfFileName(name: name)}.${yfFileEnd(form: form)}';

/// Asks where to put it, and writes it there. False when the person went back.
Future<bool> saveFile(String name, Uint8List bytes) async =>
    await FilePicker.saveFile(fileName: name, bytes: bytes) != null;

/// Hands a file to another app.
Future<void> shareFile(String name, Uint8List bytes) async {
  final f = File('${Folder.folder('out').path}/$name');
  await Folder.write(f, bytes);
  try {
    await handOver(files: [f.path]);
  } on Object {
    // A computer without a share window: it can still be put somewhere.
    if (Platform.isAndroid || Platform.isIOS) rethrow;
    await saveFile(name, bytes);
  }
}

/// Files that other apps gave: read from the disk, shown by `/file`.
class OpenedFile {
  const OpenedFile(this.path, this.name);
  final String path, name;
}

/// Lets the person choose a file.
Future<OpenedFile?> chooseFile() async {
  final r = await FilePicker.pickFiles(type: FileType.any);
  final f = r.firstOrNull;
  return f?.path == null ? null : OpenedFile(f!.path!, f.name);
}

/// The lines of a layer as they lie on the map, and its marks, from what the core gives for the map.
({List<List<Point>> lines, List<(Point, String)> marks}) partsOf(String geojson) {
  final lines = <List<Point>>[], marks = <(Point, String)>[];
  Point at(Object? c) => (((c! as List)[0] as num).toDouble(), ((c as List)[1] as num).toDouble());
  for (final f in ((jsonDecode(geojson) as Map)['features'] as List).cast<Map>()) {
    final g = f['geometry'] as Map, c = g['coordinates'] as List;
    switch (g['type']) {
      case 'LineString':
        lines.add([for (final p in c) at(p)]);
      case 'MultiLineString':
        for (final l in c) {
          lines.add([for (final p in l as List) at(p)]);
        }
      case 'Point':
        marks.add((at(c), '${(f['properties'] as Map?)?['name'] ?? ''}'));
    }
  }
  return (lines: lines, marks: marks);
}
