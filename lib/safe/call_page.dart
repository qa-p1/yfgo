import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/knock.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/tones.dart';
import '../core/ui/colours.dart';
import '../core/words/words.dart';

const _caller = Setting('call.name', '');

/// "Fake call": the phone rings when you want to leave.
class CallPage extends ConsumerStatefulWidget {
  const CallPage({super.key});
  @override
  ConsumerState<CallPage> createState() => _CallPageState();
}

class _CallPageState extends ConsumerState<CallPage> {
  late final _name = TextEditingController(text: ref.read(settingsProvider.notifier).get(_caller));
  int _in = 0;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MapPage(
    head: PageTop(w('Let my phone ring')),
    children: [
      Text(
        w('A call that is none, for when you want to leave. Keep yfgo open: the screen turns dark until it rings.'),
        style: YfType.body.copyWith(color: context.yf.inkSoft),
      ),
      YfField(
        controller: _name,
        hint: w('Who calls? Mum'),
        icon: Ph.user,
        onPage: true,
        onChanged: (x) => ref.read(settingsProvider.notifier).put(_caller, x.trim()),
        onSubmitted: (_) => FocusScope.of(context).unfocus(),
      ),
      YfChips<int>(
        value: _in,
        choices: [
          YfChoice(0, w('Now')),
          YfChoice(15, w('In {n} seconds', {'n': 15})),
          YfChoice(60, w('In one minute')),
          YfChoice(300, w('In {n} minutes', {'n': 5})),
        ],
        onChanged: (x) => setState(() => _in = x),
      ),
      YfPrimaryButton(
        label: w('Ring'),
        icon: Ph.phoneIncoming,
        onTap: () {
          FocusScope.of(context).unfocus();
          context.push('/safe/ring', extra: (_name.text.trim(), _in));
        },
      ),
    ],
  );
}

/// The screen of the call: dark until it rings, then like a phone.
class RingPage extends StatefulWidget {
  const RingPage({super.key, required this.name, required this.wait});
  final String name;
  final int wait;
  @override
  State<RingPage> createState() => _RingPageState();
}

class _RingPageState extends State<RingPage> {
  final _loop = Loop();
  Timer? _start, _knock, _count;
  bool _rings = false;
  int? _talks;

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable().ignore();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive);
    _start = Timer(Duration(seconds: widget.wait), _ring);
  }

  void _ring() {
    if (!mounted) return;
    setState(() => _rings = true);
    _loop.play('ring', ringing());
    Knock.long();
    _knock = Timer.periodic(const Duration(seconds: 3), (_) => Knock.long());
  }

  void _take() {
    _knock?.cancel();
    _loop.stop();
    setState(() => _talks = 0);
    _count = Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _talks = _talks! + 1));
  }

  @override
  void dispose() {
    _start?.cancel();
    _knock?.cancel();
    _count?.cancel();
    _loop.stop();
    WakelockPlus.disable().ignore();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = yfgoDark, name = widget.name.isEmpty ? w('Mum') : widget.name, t = _talks;
    Widget round(IconData icon, String word, Color back, Color ink, VoidCallback onTap) => Column(
      spacing: 10,
      children: [
        YfPress(
          onTap: onTap,
          label: word,
          color: back,
          radius: 40,
          child: SizedBox.square(dimension: 78, child: Icon(icon, size: 34, color: ink)),
        ),
        ExcludeSemantics(
          child: Text(word, style: YfType.body.copyWith(color: p.ink)),
        ),
      ],
    );
    void end() => Navigator.of(context).pop();
    return ColoredBox(
      color: p.bg,
      child: !_rings
          // Nothing but dark. Two taps leave it.
          ? Semantics(
              label: w('It rings soon. Tap twice to stop.'),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onDoubleTap: end,
                child: const SizedBox.expand(),
              ),
            )
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(40, 70, 40, 50),
                child: Column(
                  children: [
                    Text(name, style: YfType.headline.copyWith(color: p.ink, fontSize: 40)),
                    const SizedBox(height: 8),
                    Text(
                      t == null
                          ? w('mobile')
                          : '${(t ~/ 60).toString().padLeft(2, '0')}:${(t % 60).toString().padLeft(2, '0')}',
                      style: YfType.body.copyWith(color: p.inkSoft, fontSize: 18),
                    ),
                    const Spacer(),
                    if (t == null)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          round(PhFill.phoneDisconnect, w('Decline'), p.warn, p.bg, end),
                          round(PhFill.phone, w('Accept'), p.accent, p.onAccent, _take),
                        ],
                      )
                    else
                      round(PhFill.phoneDisconnect, w('End'), p.warn, p.bg, end),
                  ],
                ),
              ),
            ),
    );
  }
}
