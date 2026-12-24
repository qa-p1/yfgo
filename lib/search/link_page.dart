import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import 'search.dart';

/// "Any link opens here": Google Maps, Apple Maps, OpenStreetMap, WhatsApp, geo:, and every code for a point.
class LinkPage extends ConsumerStatefulWidget {
  const LinkPage({super.key, this.text = ''});

  /// What another app shared with yfgo.
  final String text;
  @override
  ConsumerState<LinkPage> createState() => _LinkPageState();
}

class _LinkPageState extends ConsumerState<LinkPage> {
  late final _text = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _open(String s) {
    if (s.trim().isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    Search.ask(context, s.trim());
  }

  @override
  Widget build(BuildContext context) => MapPage(
    head: PageTop(w('Paste any link or address')),
    children: [
      YfField(
        controller: _text,
        onPage: true,
        icon: Ph.linkSimple,
        hint: w('Google Maps, Apple Maps, WhatsApp, geo:'),
        onSubmitted: _open,
        trailing: YfIconButton(
          icon: Ph.clipboardText,
          label: w('Paste'),
          onTap: () async {
            final t = (await Clipboard.getData('text/plain'))?.text ?? '';
            if (!mounted) return;
            if (t.trim().isEmpty) return showYfToast(this.context, w('There is nothing to paste.'));
            _text.text = t;
            _open(t);
          },
        ),
      ),
      YfPrimaryButton(label: w('Open it'), icon: Ph.arrowRight, onTap: () => _open(_text.text)),
      YfCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Text(w('What yfgo can read'), style: YfType.strong.copyWith(color: context.yf.ink)),
            for (final s in [
              w('Links of Google Maps, Apple Maps, OpenStreetMap, Waze, Organic Maps and WhatsApp'),
              w('Degrees, minutes and seconds, UTM, MGRS, Plus codes, geohash and DIGIPIN'),
              w('An address as people write it, with floor and shop'),
            ])
              Text(s, style: YfType.caption.copyWith(color: context.yf.inkSoft)),
            Text(
              w('Only a short link is opened once, to see where it leads. Everything else is read on this device.'),
              style: YfType.caption.copyWith(color: context.yf.inkSoft),
            ),
          ],
        ),
      ),
    ],
  );
}
