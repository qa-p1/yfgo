import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/app.dart';
import 'package:yfgo/core/opened.dart';

void main() {
  test('what a program was started with', () {
    final f = File('${Directory.systemTemp.path}/a b.gpx')..writeAsStringSync('x');
    addTearDown(f.deleteSync);
    expect(Opened.ofArgument(f.path)!.name, 'a b.gpx');
    expect(Opened.ofArgument(f.uri.toString())!.path, f.path);
    expect(Opened.ofArgument('geo:28.6,77.2')!.text, 'geo:28.6,77.2');
    expect(Opened.ofArgument('--verbose'), isNull);
    expect(Opened.ofArgument(''), isNull);
    expect(Opened.ofArgument(r'C:\not\there.gpx'), isNull);
  });
  test('pictures, links and shortcuts', () {
    expect(const Opened(path: '/x', name: 'IMG_1.JPG').isPicture, isTrue);
    expect(const Opened(path: '/x', name: 'ride.gpx').isPicture, isFalse);
    expect(shortcut('yfgo://home'), '/go?to=home&start=1');
    expect(shortcut('geo:1,2'), isNull);
    expect(shortcut('https://maps.google.com/?q=1,2'), isNull);
  });
}
