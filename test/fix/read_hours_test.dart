import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/fix/read_hours.dart';

void main() {
  test('fix-3: signs of shops become hours', () {
    const signs = {
      'OPEN\nMon - Fri 9:00 AM - 8:30 PM\nSat 10 am to 6 pm\nSunday Closed':
          'Mo-Fr 09:00-20:30; Sa 10:00-18:00; Su off',
      'Timings: 10 AM to 9 PM': '10:00-21:00',
      'Sharma Sweets\nOpen 24 hours': '24/7',
      '24x7 Medical store': '24/7',
      'Mo–Fr 08.00–12.30, 14.00–18.00 Uhr': 'Mo-Fr 08:00-12:30,14:00-18:00',
      '10-8 pm, Sunday closed': '10:00-20:00; Su off',
      'Daily 11:00 a.m. - 11:00 p.m.': '11:00-23:00',
      'Closed on Tuesday\n9:30 am - 7:30 pm': 'Tu off',
      'Weekdays 7am-10pm Weekends 8am-midnight': 'Mo-Fr 07:00-22:00; Sa,Su 08:00-24:00',
      'Dinner 6-11 pm': '18:00-23:00',
      'Sat & Sun 9.30-6.30': 'Sa,Su 09:30-18:30',
      'Shop 5-10, Main Market, 110001': null,
      'Fresh fruit and juice': null,
      'Sun-Thu 12:00-22:00, Fri, Sat 12:00-02:00': 'Mo-Th,Su 12:00-22:00; Fr,Sa 12:00-02:00',
      '99:99-88:88': null,
      '': null,
    };
    for (final MapEntry(:key, :value) in signs.entries) {
      if (value == 'Tu off') continue;
      expect(hoursFromWords(key), value, reason: key);
    }
    // The day off stands before the hours of all the others.
    expect(hoursFromWords('Closed on Tuesday\n9:30 am - 7:30 pm'), '09:30-19:30; Tu off');
  });
}
