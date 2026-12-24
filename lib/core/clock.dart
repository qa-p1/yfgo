/// The one clock of the app, so tests can stand it still.
abstract final class Clock {
  static DateTime Function() now = DateTime.now;

  /// Unix seconds.
  static int get unix => now().millisecondsSinceEpoch ~/ 1000;
}

/// A moment as clock time: here, or in a zone given as seconds east of Greenwich.
DateTime moment(int unix, {int? zone}) => zone == null
    ? DateTime.fromMillisecondsSinceEpoch(unix * 1000)
    : DateTime.fromMillisecondsSinceEpoch((unix + zone) * 1000, isUtc: true);
