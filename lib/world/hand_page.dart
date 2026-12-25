import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/errors.dart';
import '../core/net/lan.dart';
import '../core/open.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';
import '../map/ui/qr.dart';
import 'download.dart';
import 'hand.dart';
import 'regions.dart';
import 'save_page.dart';

/// Gives a saved region to a device beside this one. It ends when the page is closed.
class GivePage extends ConsumerStatefulWidget {
  const GivePage({super.key, required this.id});
  final String id;
  @override
  ConsumerState<GivePage> createState() => _GivePageState();
}

class _GivePageState extends ConsumerState<GivePage> {
  LanGive? _give;
  AppFailure? _failure;
  int _sent = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    setState(() => _failure = null);
    try {
      final r = ref.read(regionsProvider).firstWhere((r) => r.id == widget.id);
      final g = await giveRegion(await ref.read(downloadsProvider.notifier).own(r));
      if (!mounted) return await g.close();
      g.sent.listen((n) => mounted ? setState(() => _sent = n) : null);
      setState(() => _give = g);
    } on Object catch (e) {
      if (mounted) setState(() => _failure = AppFailure.of(e));
    }
  }

  @override
  void dispose() {
    _give?.close().ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(amountsProvider), g = _give, p = context.yf;
    final r = ref.watch(regionsProvider).where((r) => r.id == widget.id).firstOrNull;
    final all = r?.size ?? 0;
    return MapPage(
      rest: SheetRest.full,
      head: PageTop(w('Give it to a friend')),
      children: [
        if (_failure != null)
          CalmCard(_failure!.say, icon: Ph.wifiSlash, action: w('Try again'), onAction: _open)
        else if (g == null)
          const RowsComing(rows: 1)
        else ...[
          Text(
            w('On the other device open Offline maps, then "Get a map from a friend", and scan this.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
          Center(child: QrCard('${g.link}')),
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                PlainRow.underText(context, w('Without a camera, type this there:')),
                SelectableText(
                  '${g.address}  ${g.code}',
                  style: YfType.numberSmall.copyWith(fontSize: 20, color: p.ink),
                ),
              ],
            ),
          ),
          if (_sent > 0)
            YfCard(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _sent >= all
                      ? w('It is there.')
                      : w('{done} of {all}', {'done': a.bytes(_sent), 'all': a.bytes(all)}),
                  style: YfType.strong.copyWith(color: p.ink),
                ),
              ),
            ),
          CalmCard(
            w('Both devices must be in the same Wi-Fi. A hotspot of one of them is enough.'),
            icon: Ph.wifiHigh,
            detail: w('Nothing goes over the internet. It ends when you leave this page.'),
          ),
        ],
      ],
    );
  }
}

/// Takes a region from a device beside this one, or from a file.
class TakePage extends ConsumerStatefulWidget {
  const TakePage({super.key, this.link});

  /// What a scanned code said.
  final String? link;
  @override
  ConsumerState<TakePage> createState() => _TakePageState();
}

class _TakePageState extends ConsumerState<TakePage> {
  final _text = TextEditingController();
  Taking? _taking;
  AppFailure? _failure;
  int _done = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.link case final l?) unawaited(_open(l));
  }

  @override
  void dispose() {
    _taking?.close();
    _text.dispose();
    super.dispose();
  }

  /// `http://192.168.1.20:40112/123456`, or the address and the six digits with a space between.
  static Uri? linkOf(String s) {
    final t = s.trim();
    final u = Uri.tryParse(t);
    if (u != null && u.scheme == 'http' && u.pathSegments.length == 1) return u;
    final m = RegExp(r'^(\d{1,3}(?:\.\d{1,3}){3}):(\d{2,5})[\s/]+(\d{6})$').firstMatch(t);
    return m == null ? null : Uri.parse('http://${m[1]}:${m[2]}/${m[3]}');
  }

  Future<void> _open(String s) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final u = linkOf(s);
    if (u == null) {
      return setState(
        () => _failure = AppFailure('code', w('Type the numbers as they are shown on the other device.')),
      );
    }
    setState(() {
      _failure = null;
      _busy = true;
    });
    try {
      _taking?.close();
      final t = await Taking.open(u, ref.read(regionHomeProvider));
      if (!mounted) return t.close();
      setState(() => _taking = t);
    } on Object catch (e) {
      if (mounted) setState(() => _failure = AppFailure.of(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _take() async {
    final t = _taking!, regions = ref.read(regionsProvider.notifier);
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await t.run((d) => mounted ? setState(() => _done = d) : null);
      await _ended(regions, t.name);
    } on Object catch (e) {
      if (mounted) setState(() => _failure = AppFailure.of(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The region stands on the disk now. The list hears of it also when this page is gone.
  Future<void> _ended(Regions regions, String name) async {
    await regions.again();
    if (!mounted) return;
    showYfToast(context, w('{name} is saved.', {'name': name}));
    context.go('/offline');
  }

  Future<void> _file() async {
    final path = await fromDevice(
      context,
      () async => (await FilePicker.pickFiles(type: FileType.any)).firstOrNull?.path,
    );
    if (path == null || !mounted) return;
    final regions = ref.read(regionsProvider.notifier);
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final r = await unpackRegion(File(path), ref.read(regionHomeProvider));
      await _ended(regions, r.name);
    } on Object catch (e) {
      if (mounted) setState(() => _failure = AppFailure.of(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(amountsProvider), t = _taking, p = context.yf;
    return MapPage(
      rest: SheetRest.full,
      head: PageTop(w('Get a map from a friend')),
      children: [
        if (t == null) ...[
          Text(
            w('On the other device open a saved map and tap "Give it to a friend".'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
          if ((Platform.isAndroid || Platform.isIOS || Platform.isMacOS) && hasPage(ref, '/scan'))
            YfPrimaryButton(
              icon: Ph.qrCode,
              label: w('Scan the code'),
              onTap: () async {
                final s = await context.push<String>('/scan?give=1');
                if (s != null && mounted) await _open(s);
              },
            ),
          YfField(
            controller: _text,
            hint: w('Numbers from the other device'),
            icon: Ph.numpad,
            keyboard: TextInputType.text,
            onPage: true,
            onSubmitted: _open,
            trailing: YfIconButton(icon: Ph.arrowRight, label: w('Go'), onTap: () => _open(_text.text)),
          ),
          YfQuietButton(icon: Ph.fileArrowDown, label: w('Open a map file'), onPage: true, onTap: _busy ? null : _file),
        ] else
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                PlainRow.titleText(context, t.name),
                PlainRow.underText(
                  context,
                  _busy ? w('{done} of {all}', {'done': a.bytes(_done), 'all': a.bytes(t.size)}) : a.bytes(t.size),
                ),
                if (_busy)
                  LinearProgressIndicator(
                    value: t.size == 0 ? null : _done / t.size,
                    color: p.accent,
                    backgroundColor: p.raised,
                  )
                else
                  YfPrimaryButton(icon: Ph.downloadSimple, label: w('Take it'), onTap: _take),
              ],
            ),
          ),
        if (_busy && t == null) const RowsComing(rows: 1),
        if (_failure != null) CalmCard(_failure!.say, icon: Ph.info),
      ],
    );
  }
}
