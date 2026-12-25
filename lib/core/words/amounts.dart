import '../clock.dart';
import 'words.dart';

/// Distances, times and hours, written the way the person's part of the world does.
class Amounts {
  const Amounts({
    this.miles = false,
    this.yards = false,
    this.halfDay = false,
    this.comma = false,
    this.fahrenheit = false,
  });

  /// What people use in a country. [region] is its two letters, [language] decides the comma in numbers.
  factory Amounts.usual(String region, String language) => Amounts(
    miles: const {'US', 'GB', 'LR', 'MM'}.contains(region),
    yards: region == 'GB',
    halfDay:
        const {
          'US',
          'GB',
          'CA',
          'AU',
          'NZ',
          'IN',
          'PK',
          'BD',
          'PH',
          'EG',
          'SA',
          'MY',
          'CO',
          'MX',
          'KR',
        }.contains(region) &&
        region != 'IN' &&
        region != 'GB',
    comma:
        const {'es', 'fr', 'de', 'pt', 'it', 'nl', 'pl', 'tr', 'ru', 'uk', 'id', 'vi'}.contains(language) &&
        region != 'MX',
    fahrenheit: const {'US', 'LR', 'BS', 'BZ', 'KY', 'PW'}.contains(region),
  );

  final bool miles;

  /// Yards and not feet for short ways.
  final bool yards;

  /// 5:30 pm and not 17:30.
  final bool halfDay;
  final bool comma;
  final bool fahrenheit;

  Amounts copy({bool? miles, bool? yards, bool? halfDay, bool? comma, bool? fahrenheit}) => Amounts(
    miles: miles ?? this.miles,
    yards: yards ?? this.yards,
    halfDay: halfDay ?? this.halfDay,
    comma: comma ?? this.comma,
    fahrenheit: fahrenheit ?? this.fahrenheit,
  );

  /// A number with so many places after the point.
  String number(num n, [int places = 0]) {
    final s = n.toStringAsFixed(places), minus = s.startsWith('-');
    final p = (minus ? s.substring(1) : s).split('.');
    final whole = p[0].replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]}${comma ? '.' : ','}');
    return '${minus ? '-' : ''}$whole${p.length > 1 ? '${comma ? ',' : '.'}${p[1]}' : ''}';
  }

  /// A radius to choose, without a nought behind it: 500 m, 2 km.
  String within(double metres) => miles
      ? w('{n} mi', {'n': number(metres / 1609.344, 1)})
      : metres < 1000
      ? w('{n} m', {'n': number(metres)})
      : w('{n} km', {'n': number(metres / 1000)});

  /// 80 m, 1.4 km, 12 km. Miles with feet or yards where people use them.
  String way(double metres) {
    if (miles) {
      final mi = metres / 1609.344;
      if (mi < 0.1) {
        return yards
            ? w('{n} yd', {'n': number(_round(metres / 0.9144))})
            : w('{n} ft', {'n': number(_round(metres / 0.3048))});
      }
      return w('{n} mi', {'n': mi < 10 ? number(mi, 1) : number(mi)});
    }
    if (metres < 995) return w('{n} m', {'n': number(_round(metres))});
    final km = metres / 1000;
    return w('{n} km', {'n': km < 9.95 ? number(km, 1) : number(km)});
  }

  static num _round(double v) => v < 10 ? v.round() : (v < 100 ? (v / 5).round() * 5 : (v / 10).round() * 10);

  /// Height in metres or feet.
  String height(double metres) =>
      miles && !yards ? w('{n} ft', {'n': number(metres / 0.3048)}) : w('{n} m', {'n': number(metres)});

  String speed(double metresASecond) => number(metresASecond * (miles ? 2.236936 : 3.6));
  String get speedWord => miles ? w('mph') : w('km/h');

  /// 24 min, 1 h 05, 2 days.
  String time(double seconds) {
    final m = (seconds / 60).round();
    if (m < 1) return w('1 min');
    if (m < 60) return w('{n} min', {'n': m});
    if (m < 48 * 60) return w('{h} h {m}', {'h': m ~/ 60, 'm': '${m % 60}'.padLeft(2, '0')});
    return wn((m / 1440).round(), '{n} day', '{n} days');
  }

  /// 17:30 or 5:30 pm, in the zone of the device unless [zone] (seconds east of Greenwich) is given.
  String hour(int unix, {int? zone}) {
    final t = moment(unix, zone: zone);
    final m = '${t.minute}'.padLeft(2, '0');
    if (!halfDay) return '${'${t.hour}'.padLeft(2, '0')}:$m';
    return '${(t.hour + 11) % 12 + 1}:$m ${t.hour < 12 ? w('am') : w('pm')}';
  }

  /// 24 Dec, and with its year when that is another one.
  String day(int unix, {int? zone}) {
    const names = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final t = moment(unix, zone: zone);
    final parts = {'day': t.day, 'month': w(names[t.month - 1]), 'year': t.year};
    return t.year == Clock.now().year ? w('{day} {month}', parts) : w('{day} {month} {year}', parts);
  }

  String heat(double celsius) => '${(fahrenheit ? celsius * 9 / 5 + 32 : celsius).round()}°';

  /// 2.8 MB, 5.3 GB.
  String bytes(num b) {
    if (b < 1000 * 1000) return '${number((b / 1000).ceil())} KB';
    if (b < 1e9) return '${number(b / 1e6, b < 1e7 ? 1 : 0)} MB';
    return '${number(b / 1e9, 1)} GB';
  }

  String area(double m2) {
    if (miles) {
      final acres = m2 / 4046.856;
      return acres < 640
          ? w('{n} acres', {'n': number(acres, acres < 10 ? 1 : 0)})
          : w('{n} sq mi', {'n': number(acres / 640, acres < 640000 ? 1 : 0)});
    }
    if (m2 < 10000) return w('{n} m²', {'n': number(m2)});
    if (m2 < 1e6) return w('{n} ha', {'n': number(m2 / 1e4, 1)});
    return w('{n} km²', {'n': number(m2 / 1e6, m2 < 1e9 ? 1 : 0)});
  }

  Map<String, Object> toJson() => {'mi': miles, 'yd': yards, '12': halfDay, ',': comma, 'F': fahrenheit};
  factory Amounts.fromJson(Map<String, Object?> j) => Amounts(
    miles: j['mi'] == true,
    yards: j['yd'] == true,
    halfDay: j['12'] == true,
    comma: j[','] == true,
    fahrenheit: j['F'] == true,
  );
}
