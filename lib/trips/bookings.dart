import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/files.dart';
import '../core/db/db.dart' as db show Row;
import '../core/db/db.dart' hide Row;
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/leave.dart';
import '../core/open.dart';
import '../core/picture_words.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';
import '../directions/directions.dart';
import '../map/ui/place_row.dart';
import '../search/search.dart';
import '../world/files.dart' show chooseFile;
import 'read_booking.dart';
import 'stop_page.dart' show askTime;
import 'trip.dart';

const bookingKinds = <String, IconData>{
  'flight': Ph.airplaneTilt,
  'train': Ph.train,
  'bus': Ph.bus,
  'hotel': Ph.bed,
  'car': Ph.car,
  'event': Ph.ticket,
};

String kindWord(String k) => switch (k) {
  'flight' => w('Flight'),
  'train' => w('Train'),
  'bus' => w('Bus'),
  'hotel' => w('Hotel'),
  'car' => w('Rental car'),
  _ => w('Event'),
};

/// Something that is booked. A row of `Table.trips` with `is: book`: `kind`, `title`, `from`, `to`, `day` and `time` (days since 1970 and
/// minutes, in the time of the place), `endDay` and `endTime`, `code`, `seat`, `address`, `spot` and `file`.
class Booking {
  Booking.of(this.row);
  final db.Row row;
  String get id => row.id;
  String _s(String k) => row[k] as String? ?? '';
  int? _n(String k) => (row[k] as num?)?.toInt();
  String get kind => bookingKinds.containsKey(_s('kind')) ? _s('kind') : 'event';
  String get title => _s('title').isEmpty ? kindWord(kind) : _s('title');
  String get from => _s('from');
  String get to => _s('to');
  String get code => _s('code');
  String get seat => _s('seat');
  String get address => _s('address');
  String get file => _s('file');
  int? get day => _n('day');
  int? get time => _n('time');
  int? get endDay => _n('endDay');
  int? get endTime => _n('endTime');
  Spot? get spot => row['spot'] is Map ? Spot.fromJson((row['spot']! as Map).cast<String, Object?>()) : null;

  /// For putting them in order.
  int get start => (day ?? 1 << 20) * 1440 + (time ?? 0);
  IconData get icon => bookingKinds[kind]!;

  /// "06:40 to 08:55, DEL to BOM, code Q7XK2M".
  String line(Amounts m) {
    String hour(int t) => m.hour(t * 60, zone: 0);
    return [
      if (time != null)
        endTime == null || kind == 'hotel' ? hour(time!) : w('{a} to {b}', {'a': hour(time!), 'b': hour(endTime!)}),
      if (from.isNotEmpty && to.isNotEmpty) w('{a} to {b}', {'a': from, 'b': to}),
      if (kind == 'hotel' && endDay != null) w('until {day}', {'day': dayName(endDay!)}),
      if (seat.isNotEmpty) w('seat {n}', {'n': seat}),
      if (code.isNotEmpty) w('code {n}', {'n': code}),
    ].join(', ');
  }

  static Map<String, Object?> body(ReadBooking r) => {
    'kind': r.kind,
    'title': r.title == 'Train' || r.title == 'Bus' || r.title == 'Car' ? '' : r.title,
    'from': r.from,
    'to': r.to,
    'code': r.code,
    'seat': r.seat,
    'address': r.address,
    if (r.start case (final d, final t)) ...{'day': d, if (t >= 0) 'time': t},
    if (r.end case (final d, final t)) ...{'endDay': d, if (t >= 0) 'endTime': t},
  };
}

/// Files of trips, in a folder of the app.
abstract final class TripFiles {
  static Directory get folder => Folder.folder('trips');
  static File of(String name) => File('${folder.path}/$name');

  /// Copies a file in, and gives its new name.
  static Future<String> keep(String path, String name) async {
    final end = RegExp(r'\.[a-z0-9]{1,6}$').firstMatch(name.toLowerCase())?[0] ?? '';
    final to = '${Db.newId()}$end';
    await File(path).copy(of(to).path);
    return to;
  }

  /// Opens it with the app of the device for such files.
  static Future<void> open(String file, String name) async {
    final f = of(file);
    if (!f.existsSync()) throw AppFailure('file', w('This file is not on this device.'));
    if (Platform.isAndroid || Platform.isIOS) {
      await SharePlus.instance.share(ShareParams(files: [XFile(f.path, name: name)]));
    } else {
      await launchUrl(Uri.file(f.path));
    }
  }
}

/// The words of a file or a picture.
Future<String> wordsOfFile(String path, String name) async {
  if (RegExp(r'\.(png|jpe?g|webp|heic)$', caseSensitive: false).hasMatch(name)) return wordsIn(path);
  try {
    return await yfWordsOfFile(path: path);
  } on Object catch (e) {
    throw AppFailure.of(e);
  }
}

/// "Tickets and bookings" of a trip: what was read from files, and the files themselves.
class BookingsPage extends ConsumerStatefulWidget {
  const BookingsPage({super.key, required this.trip});
  final String trip;
  @override
  ConsumerState<BookingsPage> createState() => _BookingsPageState();
}

class _BookingsPageState extends ConsumerState<BookingsPage> {
  bool _busy = false;
  String? _said;

  Future<void> _file(Trip t) async {
    final f = await fromDevice(context, chooseFile);
    if (f == null || !mounted) return;
    setState(() {
      _busy = true;
      _said = null;
    });
    final all = ref.read(trips);
    try {
      final file = await TripFiles.keep(f.path, f.name);
      final id = await all.thing(t.id, 'file', {'name': f.name, 'file': file});
      var read = const <ReadBooking>[];
      try {
        read = readBooking(await wordsOfFile(f.path, f.name), today: t.first);
      } on Object catch (x) {
        final e = AppFailure.of(x);
        // The file is kept in any case: it can be shown at the counter.
        _said = e.say;
      }
      for (final r in read) {
        await all.thing(t.id, 'book', {...Booking.body(r), 'file': id});
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _said ??= read.isEmpty
            ? w('The file is kept. No times could be read from it, so add them by hand if you like.')
            : null;
      });
      if (read.length == 1) {
        final made = ref.read(tripThings((t.id, 'book'))).where((r) => r['file'] == id).firstOrNull;
        if (made != null) context.push('/trips/book', extra: (t.id, made.id)).ignore();
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _said = AppFailure.of(e).say;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tripProvider(widget.trip)), m = ref.watch(amountsProvider);
    if (t == null) return MapPage(head: PageTop(w('Tickets and bookings')), children: const []);
    final books = [for (final r in ref.watch(tripThings((t.id, 'book')))) Booking.of(r)]
      ..sort((a, b) => a.start.compareTo(b.start));
    final files = ref.watch(tripThings((t.id, 'file')));
    return MapPage(
      head: PageTop(w('Tickets and bookings')),
      bottom: YfPrimaryButton(
        label: _busy ? w('Reading') : w('Add a file'),
        icon: Ph.filePlus,
        busy: _busy,
        onTap: _busy ? null : () => _file(t),
      ),
      children: [
        if (books.isEmpty && files.isEmpty)
          CalmCard(
            w('Drop a booking here.'),
            icon: Ph.ticket,
            detail: w(
              'A PDF, a pass, a mail or a picture. Flight, hotel and times are read on this device and stand in the plan.',
            ),
          ),
        if (_said case final x?) CalmCard(x, icon: Ph.info),
        if (books.isNotEmpty)
          RowsCard([
            for (final b in books)
              PlainRow(
                lead: YfBadge(b.icon),
                title: PlainRow.titleText(context, b.title),
                under: PlainRow.underText(
                  context,
                  [if (b.day != null) dayName(b.day!), b.line(m)].where((x) => x.isNotEmpty).join(', '),
                ),
                onTap: () => context.push('/trips/book', extra: (t.id, b.id)),
              ),
          ]),
        YfQuietButton(
          label: w('Write one by hand'),
          icon: Ph.pencilSimple,
          onPage: true,
          onTap: () => context.push('/trips/book', extra: (t.id, '')),
        ),
        if (files.isNotEmpty) ...[
          YfSection(w('Files')),
          RowsCard([
            for (final f in files)
              PlainRow(
                lead: const YfBadge(Ph.file),
                title: PlainRow.titleText(context, '${f['name'] ?? ''}'),
                trailing: YfIconButton(
                  icon: Ph.trash,
                  label: w('Remove {name}', {'name': '${f['name'] ?? ''}'}),
                  onTap: () => ref.read(trips).removeThing(f.id).ignore(),
                ),
                onTap: () async {
                  try {
                    await TripFiles.open('${f['file']}', '${f['name']}');
                  } on Object catch (e) {
                    if (context.mounted) showYfToast(context, AppFailure.of(e).say);
                  }
                },
              ),
          ]),
        ],
      ],
    );
  }
}

/// One booking: all that was read, to correct.
class BookingPage extends ConsumerStatefulWidget {
  const BookingPage({super.key, required this.trip, this.id = ''});
  final String trip, id;
  @override
  ConsumerState<BookingPage> createState() => _BookingPageState();
}

class _BookingPageState extends ConsumerState<BookingPage> with Once {
  late final db.Row? _row = ref.read(tripThings((widget.trip, 'book'))).where((r) => r.id == widget.id).firstOrNull;
  late final Map<String, Object?> _body = {...?_row?.body};
  late final _texts = {
    for (final k in ['title', 'from', 'to', 'code', 'seat', 'address'])
      k: TextEditingController(text: '${_body[k] ?? ''}'),
  };

  @override
  void initState() {
    super.initState();
    // Made now and not when they are first drawn: a page that closes before could not make them any more.
    [_texts];
  }

  @override
  void dispose() {
    for (final t in _texts.values) {
      t.dispose();
    }
    super.dispose();
  }

  Booking get _now => Booking.of(db.Row(widget.id, _body));

  Future<void> _keep() => once(() async {
    for (final e in _texts.entries) {
      _body[e.key] = e.value.text.trim();
    }
    final out = leaver(context);
    await ref.read(trips).thing(widget.trip, 'book', _body, id: widget.id.isEmpty ? null : widget.id);
    out();
  });

  Future<void> _date(String key, int usual) async {
    DateTime of(int d) => DateTime.utc(1970).add(Duration(days: d));
    final now = of((_body[key] as num?)?.toInt() ?? usual);
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime(now.year, now.month, now.day),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (d != null && mounted)
      setState(() => _body[key] = DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ 86400000);
  }

  Future<void> _time(String key) async {
    final x = await askTime(context, (_body[key] as num?)?.toInt() ?? 12 * 60);
    if (x != null && mounted) setState(() => _body[key] = x);
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tripProvider(widget.trip)), m = ref.watch(amountsProvider), b = _now, p = context.yf;
    if (t == null) return MapPage(head: PageTop(w('Booking')), children: const []);
    final ways = const {'flight', 'train', 'bus', 'car'}.contains(b.kind);
    Widget when(String title, String day, String time, int usual) => Row(
      spacing: 8,
      children: [
        Expanded(
          flex: 2,
          child: Text(title, style: YfType.strong.copyWith(color: p.ink)),
        ),
        Expanded(
          flex: 3,
          child: YfQuietButton(
            label: _body[day] == null ? w('Day') : dayName((_body[day]! as num).toInt()),
            onTap: () => _date(day, usual),
          ),
        ),
        Expanded(
          flex: 2,
          child: YfQuietButton(
            label: _body[time] == null ? w('Time') : m.hour((_body[time]! as num).toInt() * 60, zone: 0),
            onTap: () => _time(time),
          ),
        ),
      ],
    );
    final spot = b.spot;
    return MapPage(
      head: PageTop(
        kindWord(b.kind),
        actions: [
          if (_row != null)
            YfIconButton(
              icon: Ph.trash,
              label: w('Remove {name}', {'name': b.title}),
              onTap: () {
                ref.read(trips).removeThing(widget.id).ignore();
                leave(context);
              },
            ),
        ],
      ),
      bottom: YfPrimaryButton(label: w('Keep it'), icon: Ph.check, onTap: _keep),
      children: [
        YfChips<String>(
          scroll: true,
          choices: [for (final k in bookingKinds.entries) YfChoice(k.key, kindWord(k.key), icon: k.value)],
          value: b.kind,
          onChanged: (k) => setState(() => _body['kind'] = k),
        ),
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              YfField(controller: _texts['title'], hint: b.kind == 'flight' ? w('Number, such as AI 101') : w('Name')),
              if (ways) ...[
                YfField(controller: _texts['from'], hint: w('From')),
                YfField(controller: _texts['to'], hint: w('To')),
              ] else
                YfField(controller: _texts['address'], hint: w('Address')),
              when(b.kind == 'hotel' ? w('Check in') : w('Begins'), 'day', 'time', t.first),
              when(b.kind == 'hotel' ? w('Check out') : w('Ends'), 'endDay', 'endTime', b.day ?? t.first),
              YfField(controller: _texts['code'], hint: w('Booking code')),
              if (b.kind != 'hotel') YfField(controller: _texts['seat'], hint: w('Seat')),
            ],
          ),
        ),
        RowsCard([
          PlainRow(
            lead: spot == null ? const YfBadge(Ph.mapPin) : KindBadge(spot.kind),
            title: PlainRow.titleText(context, spot?.title ?? w('Where is it on the map?')),
            under: PlainRow.underText(
              context,
              spot == null ? w('Then directions lead there with one tap') : w('Tap for directions'),
            ),
            trailing: spot == null
                ? null
                : YfIconButton(
                    icon: Ph.x,
                    label: w('Another place'),
                    onTap: () => setState(() => _body.remove('spot')),
                  ),
            onTap: spot != null
                ? () => Directions.open(context, spot)
                : () async {
                    final s = await Search.pick(context, title: w('Where is it?'));
                    if (s != null && mounted) setState(() => _body['spot'] = s.toJson());
                  },
          ),
        ]),
      ],
    );
  }
}
