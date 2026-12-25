import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/spot.dart';

import '../app.dart';
import '../net.dart';

/// safe-4: with a screen reader every button has a name and is large enough for a finger.
void main() {
  const gate = Spot(at: (77.2295, 28.6129), name: 'India Gate', kind: 'sight');
  for (final (route, extra) in <(String, Object?)>[
    ('/', null),
    ('/search', null),
    ('/around', null),
    ('/saved', null),
    ('/trips', null),
    ('/you', null),
    ('/tools', null),
    ('/layers', null),
    ('/place', gate),
    ('/directions', gate),
    ('/departures', null),
    ('/offline', null),
    ('/weather', null),
    ('/net', null),
    ('/sos', null),
  ]) {
    testWidgets('safe-4: $route says each button', (t) async {
      final hear = t.ensureSemantics();
      await pumpApp(t, route: route == '/' ? null : route, extra: extra, overrides: [FakeNet().override]);
      await settle(t);
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      hear.dispose();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 12));
    });
  }
}
