// Proves "Who may import whom" of docs/architecture.md, and four rules of AGENTS.md: no print, no network outside
// core/net, no colours outside map/looks, nothing unfinished.
import 'dart:io';

const doors = {'search/search.dart', 'place/place.dart', 'directions/directions.dart'};

void main() {
  final wrong = <String>[];
  final files = Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'));
  for (final f in files) {
    final path = f.path.replaceAll(r'\', '/').substring(4);
    if (path.startsWith('core/bridge/')) continue;
    final from = path.contains('/') ? path.split('/').first : '';
    final text = f.readAsStringSync();
    for (final m in RegExp(r'''^(?:import|export) '([^']+)'(?: if .*)?.*;''', multiLine: true).allMatches(text)) {
      final to = m[1]!;
      if (to.startsWith('dart:') || (to.startsWith('package:') && !to.startsWith('package:yfgo/'))) continue;
      final whole = to.startsWith('package:yfgo/')
          ? to.substring('package:yfgo/'.length)
          : Uri.parse(path).resolve(to).toString();
      final folder = whole.contains('/') ? whole.split('/').first : '';
      if (from.isEmpty || folder == from || folder == 'core') continue;
      final fine = switch (from) {
        'core' => false,
        'map' || 'world' => false,
        _ => folder == 'map' || folder == 'world' || doors.contains(whole),
      };
      // World gives the map its pieces, and its page draws an area on the map.
      if (!fine && !(from == 'world' && folder == 'map')) wrong.add('$path imports $whole');
    }
    final code = text.replaceAll(RegExp(r'//.*'), '');
    void no(RegExp what, String why) {
      for (final m in what.allMatches(code)) {
        wrong.add('$path:${'\n'.allMatches(code.substring(0, m.start)).length + 1} $why');
      }
    }

    no(RegExp(r'(?<![\w.])(print|debugPrint)\('), 'prints. Use lib/core/log.dart.');
    if (!path.startsWith('core/net/')) {
      no(
        RegExp(r'\b(HttpClient|RawSocket|Socket|WebSocket|HttpServer|ServerSocket|RawDatagramSocket)\b'),
        'uses the network',
      );
      no(RegExp(r"package:http/|package:dio/"), 'uses the network');
    }
    if (!path.startsWith('map/looks/') && path != 'core/ui/colours.dart') {
      no(RegExp(r'\bColor\(0x|\bColors\.(?!transparent)|Color\.from(ARGB|RGBO)'), 'has a colour of its own');
    }
    if (RegExp(r'\b(TODO|FIXME|coming soon)\b', caseSensitive: false).hasMatch(text))
      wrong.add('$path has something unfinished');
  }
  if (wrong.isEmpty) return stdout.writeln('Imports are right.');
  wrong.forEach(stderr.writeln);
  exit(1);
}
