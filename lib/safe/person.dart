import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/open.dart';
import '../core/settings.dart';
import '../core/words/words.dart';

/// The person you trust: a name and a number, kept only on this device.
const personName = Setting('safe.name', '');
const personPhone = Setting('safe.phone', '');

/// What a helper should know: blood group, allergies. Only on this device, and shown only on the help card.
const helperNote = Setting('safe.note', '');

/// Digits and a plus, as a phone wants them.
String phoneOf(String s) => s.replaceAll(RegExp(r'[^0-9+]'), '');

/// Opens the messages of the device with everything written. The person only presses send: no app may do that by itself.
Future<void> writeTo(BuildContext context, String phone, String text) => openOut(
  context,
  'sms:${phoneOf(phone)}${Platform.isIOS || Platform.isMacOS ? '&' : '?'}body=${Uri.encodeComponent(text)}',
);

/// Asks for the person once. Null when it was closed.
class PersonCard extends ConsumerStatefulWidget {
  const PersonCard({super.key});
  @override
  ConsumerState<PersonCard> createState() => _PersonCardState();
}

class _PersonCardState extends ConsumerState<PersonCard> {
  late final _name = TextEditingController(text: ref.read(settingsProvider.notifier).get(personName));
  late final _phone = TextEditingController(text: ref.read(settingsProvider.notifier).get(personPhone));

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _keep() {
    final s = ref.read(settingsProvider.notifier);
    s.put(personName, _name.text.trim());
    s.put(personPhone, _phone.text.trim());
  }

  @override
  Widget build(BuildContext context) => YfCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Text(w('Who do you trust?'), style: YfType.strong.copyWith(color: context.yf.ink)),
        YfField(controller: _name, hint: w('Name'), icon: Ph.user, onChanged: (_) => _keep()),
        YfField(
          controller: _phone,
          hint: w('Phone number'),
          icon: Ph.phone,
          keyboard: TextInputType.phone,
          onChanged: (_) => _keep(),
          onSubmitted: (_) => FocusScope.of(context).unfocus(),
        ),
        Text(w('It stays on this device.'), style: YfType.caption.copyWith(color: context.yf.inkSoft)),
      ],
    ),
  );
}
