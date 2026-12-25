import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/voices.dart';

void main() {
  Map<Object?, Object?> v(String name, String locale, String quality, [String id = '']) => {
    'name': name,
    'locale': locale,
    'quality': quality,
    'identifier': id.isEmpty ? 'com.apple.voice.$quality.$locale.$name' : id,
  };

  test('the best voice that somebody loaded is taken, and never a joke', () {
    final all = [
      v('Samantha', 'en-US', 'default'),
      v('Zarvox', 'en-US', 'premium'),
      v('Eddy', 'en-US', 'premium', 'com.apple.eloquence.en-US.Eddy'),
      v('Rishi', 'en-IN', 'enhanced'),
      v('Daniel', 'en-GB', 'enhanced'),
      v('Lekha', 'hi-IN', 'default'),
    ];
    expect(bestVoice(all, 'en', country: 'IN')!['name'], 'Rishi');
    expect(bestVoice(all, 'en', country: 'GB')!['name'], 'Daniel');
    expect(bestVoice([...all, v('Ava', 'en-US', 'premium')], 'en', country: 'IN')!['name'], 'Ava');
    expect(bestVoice(all, 'hi'), isNull, reason: 'the system picks among plain ones');
    expect(bestVoice(null, 'en'), isNull);
    final phone = [
      {'name': 'en-in-x-ena-network', 'locale': 'en-IN', 'quality': 'very high', 'network_required': '1'},
      {'name': 'en-in-x-ena-local', 'locale': 'en-IN', 'quality': 'high', 'network_required': '0'},
    ];
    expect(bestVoice(phone, 'en'), {'name': 'en-in-x-ena-local', 'locale': 'en-IN'});
  });

  test('a text is read the way people say it', () {
    expect(spoken('In 200 metres, turn left onto NH48', 'en'), 'In 200 metres, turn left onto N H 48');
    expect(spoken('Turn right onto MG Rd', 'en'), 'Turn right onto MG Road');
    expect(spoken('Take the A9; Ring Road (West)', 'en'), 'Take the A 9, Ring Road West');
    expect(spoken('100 मीटर में NH-48 पर मुड़ें', 'hi'), '100 मीटर में N H 48 पर मुड़ें');
    expect(spoken('In 200 metres you are there', 'en'), 'In 200 metres you are there');
  });
}
