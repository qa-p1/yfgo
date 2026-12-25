// Proves "Who may import whom" of docs/architecture.md, and four rules of AGENTS.md: no print, no network outside
// core/net, no colours outside map/looks, nothing unfinished. And that no page uses `ref` after a wait without a look
// whether it is still there: whoever leaves a page early would make its work fail.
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
    wrong.addAll(leftTooEarly(path, text));
    if (RegExp(r'\b(TODO|FIXME|coming soon)\b', caseSensitive: false).hasMatch(text))
      wrong.add('$path has something unfinished');
  }
  if (wrong.isEmpty) return stdout.writeln('Imports are right.');
  wrong.forEach(stderr.writeln);
  exit(1);
}

final _waits = RegExp(
  r'\n  (?:Future<[^\n]*?>\??|void) (\w+)\((?:[^{}]|\{[^{}]*\})*?\) async \{\n(.*?)\n  \}(?:\);)?\n',
  dotAll: true,
);
final _uses = RegExp(r'\bref\.(read|watch|listen|invalidate|refresh)|\bsetState\('), _wait = RegExp(r'\bawait\b');

final _helpers = RegExp(
  r'\n  (?:[A-Z][\w<>?, ]*|void|bool|int|double) (\w+)\([^\n]*\) (?:async )?(?:\{\n(.*?)\n  \}|=>(.*?);)\n',
  dotAll: true,
);

List<String> leftTooEarly(String path, String text) {
  if (!text.contains('ConsumerState') && !text.contains('WidgetRef')) return const [];
  final out = <String>[];
  // The small functions of buttons, and those that get the `ref` of a page.
  for (final m in RegExp(r'\) async \{').allMatches(text)) {
    var deep = 0, end = m.end - 1;
    for (; end < text.length; end++) {
      if (text[end] == '{') deep++;
      if (text[end] == '}' && --deep == 0) break;
    }
    var waited = false;
    for (final (i, l) in text.substring(m.end, end).split('\n').indexed) {
      if (l.contains('mounted')) {
        waited = false;
      } else if (waited && _uses.hasMatch(l)) {
        final line = '\n'.allMatches(text.substring(0, m.end)).length + 1 + i;
        out.add('$path:$line uses the page after a wait. Look at `mounted`, or take what is needed before.');
        break;
      } else if (_wait.hasMatch(l)) {
        waited = true;
      }
    }
  }
  // Helpers of the page that use it at once: calling one after a wait is the same.
  final own = {
    for (final m in _helpers.allMatches(text))
      if (m[1] != 'initState' && m[1] != 'dispose' && m[1] != 'build')
        if (_uses.hasMatch((m[2] ?? m[3]!).split('mounted').first)) m[1]!,
  };
  final calls = own.isEmpty ? null : RegExp('(?<![.\\w])(?:${own.join('|')})\\(');
  for (final m in _waits.allMatches(text)) {
    var waited = false;
    for (final (i, l) in m[2]!.split('\n').indexed) {
      final looks = l.contains('mounted');
      if (waited && !looks && (_uses.hasMatch(l) || (calls?.hasMatch(l) ?? false))) {
        final line = '\n'.allMatches(text.substring(0, m.end - m[2]!.length - 5)).length + 1 + i;
        out.add('$path:$line uses the page after a wait. Look at `mounted`, or take what is needed before.');
        break;
      }
      if (looks) waited = false;
      if (!looks && _wait.hasMatch(l)) waited = true;
    }
  }
  return out;
}
