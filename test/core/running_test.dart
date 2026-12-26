import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/awake.dart';
import 'package:yfgo/core/running.dart';

/// Android's service, as far as yfgo sees it.
class _Service {
  _Service() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter_foreground_task/methods'),
      (call) async {
        final a = call.arguments;
        switch (call.method) {
          case 'isRunningService':
            return runs;
          case 'startService':
            if (runs) throw PlatformException(code: 'already');
            runs = true;
            types = ((a as Map)['serviceTypes'] as List).cast<int>();
            text = a['notificationContentText'] as String;
            starts++;
          case 'updateService':
            text = (a as Map)['notificationContentText'] as String;
          case 'stopService':
            runs = false;
        }
        return null;
      },
    );
  }
  bool runs = false;
  int starts = 0;
  List<int> types = [];
  String text = '';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final place = ForegroundServiceTypes.location.rawValue, data = ForegroundServiceTypes.dataSync.rawValue;

  setUp(() => Running.can = true);
  tearDown(() => Running.can = false);

  test('a drive that begins while a map is loading may use the location, and goes on when the map is there', () async {
    final s = _Service();
    await Running.on('map', title: 'Saving maps', text: 'Goa, 3%', loading: true);
    expect((s.runs, s.text), (true, 'Goa, 3%'));
    expect(s.types, [data]);

    await Running.on('drive', title: 'Left', text: '200 m');
    expect(s.types, [place], reason: 'without it the drive loses its place with the screen off');
    expect(s.text, '200 m');

    await Running.on('map', title: 'Saving maps', text: 'Goa, 90%', loading: true);
    expect(s.text, '200 m', reason: 'the turn stands before the map');
    await Running.off('map');
    expect((s.runs, s.text), (true, '200 m'));
    await Running.off('drive');
    expect(s.runs, false);
  });

  test('a map that is still loading after the drive keeps yfgo alive, without a new start from the back', () async {
    final s = _Service();
    await Running.on('drive', title: 'Left', text: '200 m');
    await Running.on('map', title: 'Saving maps', text: 'Goa, 3%', loading: true);
    expect((s.starts, s.text), (1, '200 m'));
    await Running.off('drive');
    expect((s.runs, s.starts, s.text), (true, 1, 'Goa, 3%'));
    await Running.off('map');
    expect(s.runs, false);
  });

  test('the screen stays on until the last one who needs it has gone', () {
    final a = Object(), b = Object();
    Awake.keep(a);
    Awake.keep(b);
    Awake.keep(b, on: false);
    expect(Awake.on, true, reason: 'a ticket that is closed during a drive');
    Awake.keep(a, on: false);
    expect(Awake.on, false);
  });
}
