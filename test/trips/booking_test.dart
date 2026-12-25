import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/trips/read_booking.dart';

int day(int y, int m, int d) => DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 86400000;
final today = day(2026, 12, 25);
ReadBooking one(String t) => readBooking(t, today: today).single;

/// Texts as they come out of the files of real companies, with other names and numbers.
void main() {
  test('a flight with two legs', () {
    final l = readBooking('''
IndiGo
Booking Reference: Q7XK2M     Status: CONFIRMED
Ms Asha Rao
6E 2134   Delhi (DEL) Terminal 1   Mumbai (BOM) Terminal 2
Sat, 02 Jan 2027   06:40 hrs - 08:55 hrs   Baggage 15 kg
6E 451    Mumbai (BOM) Terminal 2   Goa (GOX)
Sat, 02 Jan 2027   10:20 hrs - 11:35 hrs   Seat 14C
Total fare INR 8,450.00 GST 18%
''', today: today);
    expect(l.map((b) => b.title), ['6E 2134', '6E 451']);
    expect((l[0].from, l[0].to, l[0].code), ('DEL', 'BOM', 'Q7XK2M'));
    expect(l[0].start, (day(2027, 1, 2), 6 * 60 + 40));
    expect(l[0].end, (day(2027, 1, 2), 8 * 60 + 55));
    expect((l[1].from, l[1].to, l[1].seat), ('BOM', 'GOX', '14C'));
    expect(l[1].start, (day(2027, 1, 2), 10 * 60 + 20));
  });

  test('a flight over night, with the date before the number', () {
    final b = one('''
Your e-ticket receipt
Lufthansa   Confirmation number: 7ABC9D
Departure Friday 15 January 2027
Flight LH 761   DEL - FRA
02:50 AM        06:30 AM
''');
    expect((b.kind, b.title, b.from, b.to, b.code), ('flight', 'LH 761', 'DEL', 'FRA', '7ABC9D'));
    expect(b.start, (day(2027, 1, 15), 170));
    final late = one('Boarding pass\nFlight BA 143 LHR DEL\n15 Jan 2027 18:25 07:40\nPNR: XK2LMQ');
    expect(late.end, (day(2027, 1, 16), 7 * 60 + 40));
  });

  test('the bars of a boarding pass', () {
    final b = readBars('M1DOE/JOHN            EABC123 DELBOMAI 0101 002Y014C0025 100', today)!;
    expect((b.title, b.from, b.to, b.code, b.seat), ('AI 101', 'DEL', 'BOM', 'ABC123', '14C'));
    expect(b.start, (day(2027, 1, 2), -1));
  });

  test('hotels in three languages', () {
    final a = one('''
Your booking is confirmed at The Imperial New Delhi
Confirmation number: 3871.204.551
Check-in   Friday, January 8, 2027 (14:00 - 23:00)
Check-out  Sunday, January 10, 2027 (until 12:00)
Your reservation 2 nights, 1 room
Address: Janpath Lane, Connaught Place, New Delhi
2 guests
''');
    expect((a.kind, a.title), ('hotel', 'The Imperial New Delhi'));
    expect(a.start, (day(2027, 1, 8), 14 * 60));
    expect(a.end, (day(2027, 1, 10), 12 * 60));
    expect(a.address, 'Janpath Lane, Connaught Place, New Delhi');
    final d = one(
      'Hotel Adler Post\nBuchungsnummer: 88412903\nAnreise: Fr. 12.02.2027 ab 15:00 Uhr\nAbreise: So. 14.02.2027\n1 Zimmer',
    );
    expect((d.kind, d.title, d.code), ('hotel', 'Hotel Adler Post', '88412903'));
    expect((d.start, d.end), ((day(2027, 2, 12), 900), (day(2027, 2, 14), -1)));
    final f = one(
      "Hôtel du Nord\nVotre réservation n° 5521 pour 2 nuits\nArrivée : 3 mars 2027 à 16h00\nDépart : 5 mars 2027\nchambre room double",
    );
    expect((f.kind, f.title), ('hotel', 'Hôtel du Nord'));
    expect((f.start, f.end), ((day(2027, 3, 3), 960), (day(2027, 3, 5), -1)));
  });

  test('trains', () {
    final a = one('''
IRCTC Electronic Reservation Slip
PNR: 2459871036   Train No./Name: 12002 / NDLS BHOPAL SHTBDI   Class: CC
From: NEW DELHI (NDLS)
To: AGRA CANTT (AGC)
Departure: 06:00 28-Dec-2026   Arrival: 07:50 28-Dec-2026
Coach: C4 / 32
''');
    expect((a.kind, a.code), ('train', '2459871036'));
    expect(a.title, startsWith('12002'));
    expect((a.from, a.to), ('NEW DELHI', 'AGRA CANTT'));
    expect(a.start, (day(2026, 12, 28), 360));
    expect(a.end, (day(2026, 12, 28), 470));
    final b = one(
      'Deutsche Bahn  Online-Ticket\nICE 597  Zug\nVon Berlin Hbf\nNach München Hbf\nAbfahrt 09.01.2027 08:05 Uhr\nAnkunft 09.01.2027 12:02 Uhr\nWagen 23, Sitzplatz 45',
    );
    expect((b.kind, b.title, b.from, b.to), ('train', 'ICE 597', 'Berlin Hbf', 'München Hbf'));
    expect(b.start, (day(2027, 1, 9), 485));
    expect(b.seat, startsWith('45'));
  });

  test('a bus, a car, a concert and a calendar', () {
    final bus = one(
      'redBus ticket\nDelhi to Jaipur\nBus: Zing, Sleeper  Boarding point: Kashmere Gate\n30 Dec 2026 11:45 PM\nSeat no: U7\nPNR 7H2KLM9',
    );
    expect((bus.kind, bus.from, bus.to, bus.seat), ('bus', 'Delhi', 'Jaipur', 'U7'));
    expect(bus.start, (day(2026, 12, 30), 23 * 60 + 45));
    final car = one(
      'Car rental\nPick-up: 2 Jan 2027, 10:00\nPick-up location: Goa Airport\nDrop-off: 5 Jan 2027, 18:00\nConfirmation: GX99812',
    );
    expect((car.kind, car.from, car.code), ('car', 'Goa Airport', 'GX99812'));
    expect((car.start, car.end), ((day(2027, 1, 2), 600), (day(2027, 1, 5), 1080)));
    final show = one(
      'Order 9981\nPrateek Kuhad Live\nVenue: Jawaharlal Nehru Stadium\nSat 9 Jan 7 PM doors\nconcert ticket, Row F 12',
    );
    expect((show.kind, show.title, show.address), ('event', 'Prateek Kuhad Live', 'Jawaharlal Nehru Stadium'));
    expect(show.start, (day(2027, 1, 9), 19 * 60));
    final cal = one(
      'BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nSUMMARY:Dinner at Karim\r\nLOCATION:Gali Kababian\\, Old\r\n  Delhi\r\nDTSTART;TZID=Asia/Kolkata:20261229T203000\r\nDTEND:20261229T223000\r\nEND:VEVENT\r\nEND:VCALENDAR',
    );
    expect(
      (cal.title, cal.address, cal.start),
      ('Dinner at Karim', 'Gali Kababian, Old Delhi', (day(2026, 12, 29), 1230)),
    );
  });

  test('what is no booking gives nothing, and no price is a time', () {
    expect(readBooking('Hello, how are you?', today: today), isEmpty);
    expect(readBooking('', today: today), isEmpty);
    final b = one('Museum admission\nPrice 18.40 EUR\n4 Jan 2027 at 9:30');
    expect(b.start, (day(2027, 1, 4), 570));
  });
}
