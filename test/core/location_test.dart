import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/location.dart';
import 'package:yfgo/core/settings.dart';

/// A device that says where it is, and remembers how it was asked.
class FakeSensor extends GeolocatorPlatform {
  LocationPermission allowed = LocationPermission.whileInUse;
  bool on = true;
  StreamController<Position>? now;
  LocationSettings? how;

  @override
  Future<bool> isLocationServiceEnabled() async => on;
  @override
  Future<LocationPermission> checkPermission() async => allowed;
  @override
  Future<LocationPermission> requestPermission() async => allowed;
  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    how = locationSettings;
    final c = StreamController<Position>();
    c.onCancel = () => identical(now, c) ? now = null : null;
    return (now = c).stream;
  }

  bool get asleep => now == null;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late FakeSensor sensor;
  late ProviderContainer box;
  late MeNow me;
  late Directory home;

  Future<void> begin({bool asked = true}) async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    home = await Directory.systemTemp.createTemp('yfgo');
    Folder.root = home;
    await Settings.open();
    MeNow.testAt = null;
    GeolocatorPlatform.instance = sensor = FakeSensor();
    box = ProviderContainer();
    if (asked) box.read(settingsProvider.notifier).put(askedForLocation, true);
    me = box.read(meProvider.notifier);
    await pumpEventQueue();
  }

  tearDown(() async {
    box.dispose();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    if (home.existsSync()) await home.delete(recursive: true);
  });

  void hide() => [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ].forEach(binding.handleAppLifecycleStateChanged);
  void show() => [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ].forEach(binding.handleAppLifecycleStateChanged);

  test('the map goes on knowing where you are after a page or a drive that needed more of it', () async {
    await begin();
    expect(sensor.how!.accuracy, LocationAccuracy.high);
    me.need('guide', Need.guide);
    expect(sensor.how!.accuracy, LocationAccuracy.bestForNavigation);
    me.done('guide');
    expect(sensor.asleep, isFalse, reason: 'the point on the map would stand still for ever');
    expect(sensor.how!.accuracy, LocationAccuracy.high);
  });

  test('the diary takes little, but not while somebody looks at the map', () async {
    await begin();
    me.need('diary', Need.quiet);
    expect(sensor.how!.accuracy, LocationAccuracy.high);
    hide();
    expect(sensor.how!.accuracy, LocationAccuracy.medium);
    show();
    await pumpEventQueue();
    expect(sensor.how!.accuracy, LocationAccuracy.high);
  });

  test('a recording for days asks seldom, but the satellites: masts and Wi-Fi do not know a trail', () async {
    await begin();
    me.need('record', Need.long);
    hide();
    expect(sensor.how!.accuracy, LocationAccuracy.high);
    expect(sensor.how!.distanceFilter, greaterThanOrEqualTo(20));
  });

  test('on an iPhone the diary takes over while the app is still in front', () async {
    MeNow.beginsBefore = true;
    addTearDown(() => MeNow.beginsBefore = false);
    await begin();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(
      sensor.how!.accuracy,
      LocationAccuracy.high,
      reason: 'the switches of the phone lie over the map for a moment',
    );
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    me.need('diary', Need.quiet);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(sensor.how!.accuracy, LocationAccuracy.medium);
    final asked = sensor.how;
    binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(identical(sensor.how, asked), isTrue, reason: 'nothing is asked for again from the background');
    show();
    await pumpEventQueue();
    expect(sensor.how!.accuracy, LocationAccuracy.high);
  });

  test('behind another app the sensor sleeps, unless something needs it', () async {
    await begin();
    hide();
    expect(sensor.asleep, isTrue);
    me.need('guide', Need.guide);
    expect(sensor.asleep, isFalse);
    me.done('guide');
    expect(sensor.asleep, isTrue);
    show();
    await pumpEventQueue();
    expect(sensor.asleep, isFalse);
  });

  test('what was allowed in the settings of the device counts when one comes back', () async {
    await begin();
    sensor.allowed = LocationPermission.deniedForever;
    await me.wake();
    expect(box.read(meProvider).no, NoHere.refusedForGood);
    hide();
    sensor.allowed = LocationPermission.whileInUse;
    show();
    await pumpEventQueue();
    expect(box.read(meProvider).no, NoHere.none);
    expect(sensor.asleep, isFalse);
  });

  test('nobody is asked by coming back', () async {
    await begin(asked: false);
    sensor.allowed = LocationPermission.denied;
    hide();
    show();
    await pumpEventQueue();
    expect(sensor.asleep, isTrue);
    expect(box.read(meProvider).no, NoHere.notAsked);
  });
}
