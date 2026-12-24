import 'dart:developer' as developer;

/// Writes for the developer. Never a position, a search, the name of a place or a key.
abstract final class Log {
  /// The last lines, for "Copy the log" in About. They stay on the device.
  static final List<String> last = [];

  static void say(String part, String what) => _write(part, what, 800);
  static void warn(String part, Object what, [StackTrace? trace]) =>
      _write(part, '${what.runtimeType}: ${clean(what)}', 900, trace);

  static void _write(String part, String what, int level, [StackTrace? trace]) {
    last.add('${DateTime.now().toIso8601String().substring(11, 19)} $part: $what');
    if (last.length > 300) last.removeRange(0, 100);
    developer.log(what, name: 'yfgo.$part', level: level, stackTrace: trace);
  }

  /// Takes out numbers that could be a position, and what follows a question mark in an address.
  static String clean(Object what) => '$what'
      .replaceAll(RegExp(r'\?[^\s,)]*'), '?…')
      .replaceAll(RegExp(r'-?\d{1,3}\.\d{3,}'), '#')
      .replaceAll(RegExp(r'(key|token|secret)=[^\s&]+', caseSensitive: false), 'key=…');
}
