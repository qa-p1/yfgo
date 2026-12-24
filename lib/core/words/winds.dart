import 'words.dart';

/// "south west", for a direction in degrees from north over east.
String wind(double degrees) => switch ((degrees / 45).round() % 8) {
  0 => w('north'),
  1 => w('north east'),
  2 => w('east'),
  3 => w('south east'),
  4 => w('south'),
  5 => w('south west'),
  6 => w('west'),
  _ => w('north west'),
};
