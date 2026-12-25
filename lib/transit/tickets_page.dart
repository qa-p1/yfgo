import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart' hide Table;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/db/db.dart' show Table, dbProvider;
import '../core/leave.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/words.dart';
import 'ticket_card.dart';
import 'tickets.dart';

/// All tickets in one place, those of today first.
class TicketsPage extends ConsumerWidget {
  const TicketsPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(amountsProvider);
    final l = [...?ref.watch(ticketsProvider).value]
      ..sort((a, b) {
        int key(Ticket t) => t.old ? 1 << 40 : (t.day == 0 ? 1 << 39 : t.day);
        return key(a).compareTo(key(b));
      });
    return MapPage(
      head: PageTop(w('Tickets')),
      bottom: YfPrimaryButton(label: w('Add a ticket'), icon: Ph.plus, onTap: () => context.push('/tickets/add')),
      children: [
        if (l.isEmpty)
          YfEmpty(
            icon: Ph.ticket,
            title: w('No ticket yet'),
            detail: w('Keep the code or a picture here. During a ride it comes up at the gate.'),
          )
        else
          YfCard.rows([
            for (final t in l)
              YfRow(
                icon: Ph.ticket,
                title: t.name,
                detail: [
                  if (t.old) w('over'),
                  t.day > 0 ? (t.today ? w('today') : m.day(t.day)) : w('always good'),
                  if (t.station.isNotEmpty) t.station,
                ].join(', '),
                onTap: () => context.push('/tickets/show', extra: t),
              ),
          ]),
      ],
    );
  }
}

/// One ticket, large, while the screen stays on.
class TicketPage extends ConsumerStatefulWidget {
  const TicketPage({super.key, required this.ticket});
  final Ticket ticket;
  @override
  ConsumerState<TicketPage> createState() => _TicketPageState();
}

class _TicketPageState extends ConsumerState<TicketPage> with Once {
  @override
  void initState() {
    super.initState();
    _awake(true);
  }

  static Future<void> _awake(bool on) async {
    try {
      await WakelockPlus.toggle(enable: on);
    } on Object catch (e) {
      Log.say('ticket', '${e.runtimeType}');
    }
  }

  @override
  void dispose() {
    _awake(false);
    super.dispose();
  }

  Future<void> _remove() => once(() async {
    final db = ref.read(dbProvider), t = widget.ticket;
    await db.remove(Table.tickets, t.id);
    if (!mounted) return;
    showYfToast(context, w('Removed.'), action: w('Undo'), onAction: () => Tickets.keep(db, t));
    leave(context);
  });

  @override
  Widget build(BuildContext context) {
    final t = widget.ticket, m = ref.watch(amountsProvider), p = context.yf;
    return MapPage(
      rest: SheetRest.full,
      head: PageTop(
        t.name,
        actions: [YfIconButton(icon: Ph.trash, label: w('Remove this ticket'), onTap: _remove)],
      ),
      children: [
        Center(child: TicketFace(t, size: 300)),
        Text(
          [if (t.station.isNotEmpty) t.station, t.day > 0 ? m.day(t.day) : w('Good until you remove it')].join(', '),
          textAlign: TextAlign.center,
          style: YfType.body.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}

/// Adds a ticket: scan its code, take a picture, or type what the code says.
class AddTicketPage extends ConsumerStatefulWidget {
  const AddTicketPage({super.key, this.station = '', this.at});
  final String station;
  final Point? at;
  @override
  ConsumerState<AddTicketPage> createState() => _AddTicketPageState();
}

class _AddTicketPageState extends ConsumerState<AddTicketPage> with Once {
  static final bool _phone = Platform.isAndroid || Platform.isIOS;
  late final _name = TextEditingController(
    text: widget.station.isEmpty ? '' : w('From {station}', {'station': widget.station}),
  );
  final _code = TextEditingController();
  String _file = '';
  int _day = 0;
  bool _here = true, _scan = false, _otherCode = false;

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _picture({required bool camera}) async {
    try {
      final f = await ImagePicker().pickImage(
        source: camera ? ImageSource.camera : ImageSource.gallery,
        maxWidth: 2000,
      );
      if (f == null) return;
      final name = await Tickets.picture(f.path);
      if (mounted) setState(() => _file = name);
    } on Object catch (e) {
      Log.warn('ticket', e);
      if (mounted) showYfToast(context, w('No picture came. Is it allowed?'));
    }
  }

  void _found(BarcodeCapture c) {
    final b = c.barcodes.where((x) => (x.rawValue ?? '').isNotEmpty).firstOrNull;
    if (b == null || !_scan) return;
    setState(() {
      _scan = false;
      // Only a QR code can be drawn again from its text so that a gate reads it.
      _otherCode = b.format != BarcodeFormat.qrCode;
      if (!_otherCode) _code.text = b.rawValue!;
    });
  }

  Future<void> _keep() => once(() async {
    final t = Ticket(
      id: '',
      name: _name.text.trim().isEmpty ? w('Ticket') : _name.text.trim(),
      code: _code.text.trim(),
      file: _file,
      day: _day,
      station: _here ? widget.station : '',
      at: _here ? widget.at : null,
    );
    await Tickets.keep(ref.read(dbProvider), t);
    if (!mounted) return;
    showYfToast(context, w('Kept.'));
    leave(context);
  });

  @override
  Widget build(BuildContext context) {
    final p = context.yf, ready = _code.text.trim().isNotEmpty || _file.isNotEmpty;
    final now = Clock.now(), today = DateTime(now.year, now.month, now.day);
    final m = ref.watch(amountsProvider);
    return MapPage(
      rest: SheetRest.full,
      head: PageTop(w('Add a ticket')),
      bottom: YfPrimaryButton(label: w('Keep it'), icon: Ph.check, onTap: ready ? _keep : null),
      children: [
        if (_scan)
          ClipRRect(
            borderRadius: BorderRadius.circular(YfRadii.card),
            child: SizedBox(height: 280, child: MobileScanner(onDetect: _found)),
          )
        else if (ready)
          Center(
            child: TicketFace(Ticket(id: '', name: w('Your ticket'), code: _code.text.trim(), file: _file), size: 200),
          ),
        if (_otherCode && _file.isEmpty)
          Text(
            w('This is not a QR code, and yfgo cannot draw it again. Take a picture of it, gates read that too.'),
            style: YfType.body.copyWith(color: p.warn),
          ),
        YfCard.rows([
          if (_phone)
            YfRow(
              icon: Ph.qrCode,
              title: _scan ? w('Stop scanning') : w('Scan the code'),
              onTap: () => setState(() => _scan = !_scan),
            ),
          if (_phone) YfRow(icon: Ph.camera, title: w('Take a picture'), onTap: () => _picture(camera: true)),
          YfRow(icon: Ph.image, title: w('Choose a picture'), onTap: () => _picture(camera: false)),
        ]),
        YfField(
          controller: _name,
          onPage: true,
          icon: Ph.pencilSimple,
          hint: w('Name'),
          onChanged: (_) => setState(() {}),
        ),
        YfField(
          controller: _code,
          onPage: true,
          icon: Ph.textAa,
          hint: w('Or type what the QR code says'),
          onChanged: (_) => setState(() {}),
        ),
        YfChips<int>(
          value: _day,
          choices: [
            YfChoice(0, w('Always good')),
            for (var i = 0; i < 4; i++)
              () {
                final d = today.add(Duration(days: i, hours: 2)), at = DateTime(d.year, d.month, d.day);
                final unix = at.millisecondsSinceEpoch ~/ 1000;
                return YfChoice(unix, i == 0 ? w('Today') : (i == 1 ? w('Tomorrow') : m.day(unix)));
              }(),
          ],
          onChanged: (x) => setState(() => _day = x),
        ),
        if (widget.station.isNotEmpty)
          YfCard(
            child: YfSwitchRow(
              icon: Ph.train,
              title: w('Only at {station}', {'station': widget.station}),
              value: _here,
              onChanged: (x) => setState(() => _here = x),
            ),
          ),
        Text(w('It stays on this device.'), style: YfType.caption.copyWith(color: p.inkSoft)),
      ],
    );
  }
}
