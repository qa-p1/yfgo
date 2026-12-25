import '../core/spot.dart';

/// One line of a list: what was written, what it is called there, and its place when the list says it itself.
class AddressLine {
  AddressLine(this.text, {this.name = '', this.spot});
  final String text, name;
  Spot? spot;

  /// Others that it could be.
  List<Spot> others = const [];
  bool sure = false, looked = false;
}

const mostLines = 300;

/// Cuts a line of a table. Words between quotes stay together.
List<String> cutLine(String line, String by) {
  final out = <String>[], b = StringBuffer();
  var quoted = false;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (c == '"') {
      if (quoted && i + 1 < line.length && line[i + 1] == '"') {
        b.write('"');
        i++;
      } else {
        quoted = !quoted;
      }
    } else if (c == by && !quoted) {
      out.add(b.toString().trim());
      b.clear();
    } else {
      b.write(c);
    }
  }
  return out..add(b.toString().trim());
}

final _lat = RegExp(r'^(lat|latitude|y)$', caseSensitive: false),
    _lon = RegExp(r'^(lon|lng|long|longitude|x)$', caseSensitive: false),
    _name = RegExp(r'^(name|title|customer|shop|company|label|naam)$', caseSensitive: false),
    _part = RegExp(
      r'address|street|road|city|town|state|zip|pin|postal|country|area|locality|location',
      caseSensitive: false,
    );

/// A title may end in a number, "Address 2". "5 Main Road" is none.
final _number = RegExp(r'\d(?!$)|\d\d$|^\d');

/// Reads a column of addresses, a table with a first row of titles, or a table with coordinates.
List<AddressLine> readAddresses(String text) {
  final lines = text
      .replaceFirst('\uFEFF', '')
      .split(RegExp(r'\r\n?|\n'))
      .where((l) => l.trim().isNotEmpty)
      .take(mostLines + 1)
      .toList();
  if (lines.isEmpty) return const [];
  // A comma stands inside of addresses, too, so commas cut only below a row of titles.
  final by = lines.first.contains('\t')
      ? '\t'
      : lines.first.contains(';')
      ? ';'
      : ',';
  final head = cutLine(lines.first, by);
  int where(RegExp r) => head.indexWhere(r.hasMatch);
  final lat = where(_lat), lon = where(_lon), name = where(_name);
  final parts = [
    for (final (i, h) in head.indexed)
      if (i != name && _part.hasMatch(h) && !_number.hasMatch(h) && h.length < 30) i,
  ];
  final titled =
      (lat >= 0 && lon >= 0) ||
      (head.length > 1 && (name >= 0 || parts.isNotEmpty) && head.every((h) => h.length < 30 && !_number.hasMatch(h)));
  final out = <AddressLine>[];
  for (final line in titled ? lines.skip(1) : lines) {
    if (out.length >= mostLines) break;
    if (!titled && by == ',') {
      out.add(AddressLine(line.trim().replaceAll(RegExp(r'^"|"$'), '')));
      continue;
    }
    final c = cutLine(line, by);
    String at(int i) => i >= 0 && i < c.length ? c[i] : '';
    final said = titled && parts.isNotEmpty ? parts.map(at).where((x) => x.isNotEmpty).join(', ') : '';
    final all = c.where((x) => x.isNotEmpty).join(', ');
    final y = double.tryParse(at(lat)), x = double.tryParse(at(lon));
    final text = said.isNotEmpty ? said : (at(name).isNotEmpty && titled ? at(name) : all);
    if (text.isEmpty && (x == null || y == null)) continue;
    final a = AddressLine(text, name: at(name));
    if (x != null && y != null && x.abs() <= 180 && y.abs() <= 90) {
      a
        ..spot = Spot(at: (x, y), name: a.name.isNotEmpty ? a.name : text, source: 'you')
        ..sure = a.looked = true;
    }
    out.add(a);
  }
  return out;
}
