import 'bridge/api/codes.dart';
import 'bridge/api/hours.dart';
import 'bridge/api/search.dart';
import 'clock.dart';
import 'log.dart';
import 'words/amounts.dart';
import 'words/words.dart';

/// Opening hours in words. Texts are read once and kept, because a list asks for the same ones again and again.
abstract final class OpenHours {
  static final Map<String, YfHours?> _read = {};

  /// Null when there are none, or when nobody can read them: then show the text itself.
  static YfHours? of(String text, double lon, double lat) {
    if (text.isEmpty) return null;
    final key = '$text|${lon.toStringAsFixed(1)}|${lat.toStringAsFixed(1)}';
    if (_read.containsKey(key)) return _read[key];
    if (_read.length > 600) _read.clear();
    try {
      return _read[key] = YfHours.read(text: text, lon: lon, lat: lat);
    } on Object catch (e) {
      Log.warn('hours', e);
      return _read[key] = null;
    }
  }

  static int zone(double lon, double lat, int when) => yfZone(lon: lon, lat: lat, when: when).offset;

  /// "Open until 18:30", "Closed, opens at 09:00", null when the hours are not known. [when] is now, or the time of arrival.
  static OpenSays? say(String text, double lon, double lat, Amounts a, {int? when}) {
    final h = of(text, lon, lat);
    if (h == null) return null;
    final at = when ?? Clock.unix, n = h.now(when: at), until = n.until;
    final z = zone(lon, lat, at);
    String hour(int t) {
      final day = (t + z) ~/ 86400 - (at + z) ~/ 86400;
      final clock = a.hour(t, zone: z);
      if (day <= 0 || (day == 1 && t - at < 12 * 3600)) return clock;
      return '${day == 1 ? w('tomorrow') : weekday(((t + z) ~/ 86400 + 3) % 7)} $clock';
    }

    final feast = n.holiday == YfHoliday.maybe || (n.holiday == YfHoliday.yes && n.open == YfOpen.maybe);
    switch (n.open) {
      case YfOpen.yes:
        if (until == null || until - at > 30 * 3600) return OpenSays(w('Open'), w('all day'), true);
        final soon = until - at <= 45 * 60;
        return OpenSays(
          soon ? w('Closes soon') : w('Open'),
          soon ? w('at {t}', {'t': hour(until)}) : w('until {t}', {'t': hour(until)}),
          true,
          soon: soon,
          maybe: feast,
        );
      case YfOpen.no:
        return OpenSays(
          w('Closed'),
          until == null || until - at > 7 * 86400 ? '' : w('opens {t}', {'t': hour(until)}),
          false,
          maybe: feast,
        );
      case YfOpen.maybe:
        return OpenSays(w('Perhaps open'), n.note.isEmpty ? w('ask first') : n.note, null, maybe: true);
    }
  }

  /// 0 is Monday.
  static String weekday(int i) =>
      const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'].map(w).elementAt(i % 7);
}

/// Known to be closed at a moment, now when none is given.
bool closedNow(YfPlace p, {int? when}) =>
    OpenHours.of(p.hours, p.lon, p.lat)?.now(when: when ?? Clock.unix).open == YfOpen.no;

/// Known to be open at a moment.
bool openNow(YfPlace p, {int? when}) =>
    OpenHours.of(p.hours, p.lon, p.lat)?.now(when: when ?? Clock.unix).open == YfOpen.yes;

/// [first] in the colour of yes or no, then [rest].
class OpenSays {
  const OpenSays(this.first, this.rest, this.open, {this.soon = false, this.maybe = false});
  final String first, rest;

  /// Null when it depends.
  final bool? open;
  final bool soon;

  /// A feast or a holiday may change it.
  final bool maybe;
  String get all => rest.isEmpty ? first : '$first $rest';
}
