import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/log.dart';
import '../core/net/client.dart';
import 'regions.dart';

/// Pictures that were saved with a region, by their address: `photos.db`. One after the other: how long the address is, the
/// address, how long the picture is, the picture.
class Shelf {
  Shelf._(this._file, this._at);
  final File _file;
  final Map<String, (int, int)> _at;

  int get count => _at.length;
  bool has(String address) => _at.containsKey(address);

  static Future<Shelf> open(File f) async {
    final at = <String, (int, int)>{};
    if (!await f.exists()) return Shelf._(f, at);
    final r = await f.open();
    try {
      final end = await r.length();
      for (var i = 0; i + 8 <= end;) {
        await r.setPosition(i);
        final n = _number(await r.read(4));
        if (n > 4000 || i + 8 + n > end) break;
        final name = utf8.decode(await r.read(n), allowMalformed: true), size = _number(await r.read(4));
        if (i + 8 + n + size > end) break; // the last one was not written whole
        at[name] = (i + 8 + n, size);
        i += 8 + n + size;
      }
    } finally {
      await r.close();
    }
    return Shelf._(f, at);
  }

  static int _number(Uint8List b) => b.length < 4 ? 1 << 40 : ByteData.sublistView(b).getUint32(0, Endian.little);

  Future<void> put(String address, List<int> bytes) async {
    final name = utf8.encode(address);
    final n = ByteData(4)..setUint32(0, name.length, Endian.little);
    final m = ByteData(4)..setUint32(0, bytes.length, Endian.little);
    final b = BytesBuilder()
      ..add(n.buffer.asUint8List())
      ..add(name)
      ..add(m.buffer.asUint8List())
      ..add(bytes);
    final at = await _file.exists() ? await _file.length() : 0;
    await _file.writeAsBytes(b.takeBytes(), mode: FileMode.append, flush: true);
    _at[address] = (at + 8 + name.length, bytes.length);
  }

  Future<Uint8List?> get(String address) async {
    final a = _at[address];
    if (a == null) return null;
    final r = await _file.open();
    try {
      await r.setPosition(a.$1);
      return await r.read(a.$2);
    } finally {
      await r.close();
    }
  }
}

final _shelvesProvider = FutureProvider<List<Shelf>>((ref) async {
  final out = <Shelf>[];
  for (final r in ref.watch(regionsProvider)) {
    if (!r.parts.containsKey(Part.photos)) continue;
    try {
      out.add(await Shelf.open(File(r.file(Part.photos))));
    } on Object catch (e) {
      Log.warn('photos', e);
    }
  }
  return out;
});

/// Lets the client look into the saved regions first.
final shelfProvider = Provider<void>((ref) {
  final client = ref.watch(clientProvider);
  ref.listen(_shelvesProvider, (_, _) {});
  client.shelf = (uri) async {
    final l = ref.read(_shelvesProvider).value;
    if (l == null) return null;
    for (final s in l) {
      final b = await s.get('$uri');
      if (b != null) return b;
    }
    return null;
  };
  ref.onDispose(() => client.shelf = null);
});
