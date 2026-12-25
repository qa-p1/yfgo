import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/leave.dart';
import '../core/link/same.dart';
import '../core/open.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';
import '../map/ui/qr.dart';

/// Keeps your devices, a list or a trip the same. [link] is what somebody scanned or opened.
class SamePage extends ConsumerStatefulWidget {
  const SamePage({super.key, required this.what, this.id = '', this.name = '', this.link = ''});
  final SameWhat what;
  final String id, name, link;
  @override
  ConsumerState<SamePage> createState() => _SamePageState();
}

class _SamePageState extends ConsumerState<SamePage> {
  final _text = TextEditingController();
  late SameWhat _what = widget.what;
  late String _id = widget.id;

  /// A link that waits for a yes.
  late String _asks = widget.link;

  @override
  void initState() {
    super.initState();
    if (Same.read(_asks) case final s?) {
      _what = s.what;
      _id = s.id;
      if (ref.read(sameProvider).of(s.what, s.id)?.secret == s.secret) _asks = '';
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _join(String text) {
    final s = Same.read(text);
    if (s == null) return showYfToast(context, w('This is no code of yfgo.'));
    setState(() {
      _what = s.what;
      _id = s.id;
      _asks = '';
    });
    ref.read(sameProvider.notifier).join(text);
    FocusScope.of(context).unfocus();
  }

  Future<void> _scan() async {
    final s = await context.push<String>('/scan?give=1');
    if (s != null && mounted)
      Same.read(s) == null ? showYfToast(context, w('This is no code of yfgo.')) : setState(() => _asks = s);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, st = ref.watch(sameProvider), s = st.of(_what, _id), own = _what == SameWhat.all;
    final others = s == null ? 0 : (st.others[s.secret]?.length ?? 0), off = ref.watch(setting(onlyOffline));
    final title = switch (_what) {
      SameWhat.all => w('Your devices'),
      SameWhat.list => w('Fill it together'),
      SameWhat.trip => w('Travel together'),
    };
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(title),
          if (widget.name.isNotEmpty) Text(widget.name, style: YfType.strong.copyWith(color: p.inkSoft)),
        ],
      ),
      children: [
        if (_asks.isNotEmpty && Same.read(_asks) != null) ...[
          Text(
            own
                ? w(
                    'Everything on this device and on the other one becomes the same: places, lists, trips, vehicles, reminders and tickets.',
                  )
                : w('Somebody shares this with you. You all see it, and you all can change it.'),
            style: YfType.body.copyWith(color: p.ink),
          ),
          YfPrimaryButton(
            label: own ? w('Connect this device') : w('Take part'),
            icon: Ph.link,
            onTap: () => _join(_asks),
          ),
          YfQuietButton(label: w('Not now'), onPage: true, onTap: () => leave(context)),
        ] else if (s == null) ...[
          Text(
            own
                ? w(
                    'Your places, lists and trips on all your devices, with no account. They go sealed: nobody on the way can read them.',
                  )
                : w('Friends with the link see the same and can change it. No account.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
          YfPrimaryButton(
            label: own ? w('Connect another device') : w('Make a link'),
            icon: Ph.link,
            onTap: () => ref.read(sameProvider.notifier).start(_what, id: _id, name: widget.name),
          ),
          if (own) ...[
            YfSection(w('Or this is the other one')),
            if (hasPage(ref, '/scan'))
              YfQuietButton(label: w('Scan its code'), icon: Ph.qrCode, onPage: true, onTap: _scan),
            YfField(
              controller: _text,
              hint: w('Or paste its link here'),
              icon: Ph.link,
              onSubmitted: _join,
              trailing: YfIconButton(icon: Ph.check, label: w('Connect'), onTap: () => _join(_text.text)),
            ),
          ],
        ] else ...[
          YfCard.rows([
            YfRow(
              icon: off
                  ? Ph.wifiSlash
                  : others > 0
                  ? Ph.checkCircle
                  : Ph.clock,
              title: off
                  ? w('Waits, because yfgo is set to only offline')
                  : others > 0
                  ? wn(others, 'One other device takes part', '{n} other devices take part')
                  : w('Nobody else yet'),
              detail: st.large
                  ? w('It has grown too large for this way. A backup file still takes everything along.')
                  : others > 0
                  ? w('Changes arrive within seconds, or when the device is on again')
                  : own
                  ? w('Open "Your devices" there and scan this')
                  : w('Send the link to a friend'),
            ),
          ]),
          Center(child: QrCard(s.link)),
          YfQuietButton(
            label: w('Send the link'),
            icon: Ph.shareNetwork,
            onPage: true,
            onTap: () => sendOut(context, text: s.link),
          ),
          Text(
            own
                ? w('Whoever has this code sees everything you saved. Show it only to your own devices.')
                : w('Whoever has the link can read and change it.'),
            style: YfType.body.copyWith(color: p.ink),
          ),
          Text(
            w(
              'Photos and recorded ways stay on their device. The sealed changes pass through open relays, which cannot read them.',
            ),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
          YfQuietButton(
            label: own ? w('Disconnect this device') : w('Do not take part any more'),
            icon: Ph.linkBreak,
            onPage: true,
            onTap: () {
              ref.read(sameProvider.notifier).stop(s);
              showYfToast(context, w('What is here stays here.'));
            },
          ),
        ],
      ],
    );
  }
}
