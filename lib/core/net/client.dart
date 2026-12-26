import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../clock.dart';
import '../errors.dart';
import '../fake.dart';
import '../folder.dart';
import '../log.dart';
import '../settings.dart';
import '../words/words.dart';
import 'sources.dart';

/// Why something is asked. The person sees it in "Who it talked to".
enum Why {
  map('The map'),
  offline('A map to keep'),
  search('Your search'),
  picture('Pictures of a place'),
  story('The story of a place'),
  review('Reviews'),
  weather('Weather and air'),
  way('Your way'),
  transit('Metro and bus times'),
  warning('Warnings'),
  layer('A layer you switched on'),
  traffic('Traffic, with your key'),
  money('Exchange rates'),
  fuel('Prices of fuel and chargers'),
  fix('Your change to the map'),
  together('Your devices and friends'),
  link('A link you opened'),
  sky('Sky and planes'),
  model('A model for listening or a voice');

  const Why(this.english);
  final String english;
  String get say => w(english);
}

/// A part of a file, both ends included, as HTTP has it.
class Range {
  const Range(this.from, this.to);
  final int from, to;
  int get length => to - from + 1;
}

class Answer {
  const Answer(this.status, this.bytes, {this.type = '', this.kept = false, this.from, this.headers = const {}});
  final int status;
  final Uint8List bytes;
  final String type;

  /// It came from the device, not from the net.
  final bool kept;

  /// When it was loaded, Unix seconds.
  final int? from;
  final Map<String, String> headers;
  String get text => utf8.decode(bytes, allowMalformed: true);

  /// What it says as data. A page of a hotel's Wi-Fi or of a server with a fault is none, and says so in plain words.
  Object? get json {
    try {
      return jsonDecode(text);
    } on FormatException {
      throw AppFailure('nonsense', w('The answer makes no sense. Does this Wi-Fi ask you to sign in?'));
    }
  }
}

/// One line of "Who it talked to".
class Asked {
  Asked(this.host, this.why);
  final String host;
  final Why why;
  int times = 0;
  int kept = 0;
  int bytes = 0;
  int last = 0;
}

/// What the person switched off in "Who yfgo talked to", by the names of [Why].
const netOff = Setting<List<String>>('net.off', []);

final clientProvider = Provider<YfClient>((ref) {
  final c = YfClient(
    offline: () => ref.read(settingsProvider.notifier).get(onlyOffline),
    off: (why) => ref.read(settingsProvider.notifier).get(netOff).contains(why.name),
  );
  ref.listen(settingsProvider.select((s) => Settings.read(s, onlyOffline)), (_, on) => on ? c.hangUp() : null);
  ref.onDispose(c.close);
  return c;
});

/// The only way to the network.
class YfClient {
  YfClient({required this.offline, this.off, HttpClient Function()? make, Directory? folder, this.version = '1.0.0'})
    : _make = make ?? HttpClient.new,
      _folder = folder;

  final bool Function() offline;

  /// Whether the person does not want anybody to be asked for this.
  final bool Function(Why why)? off;
  final HttpClient Function() _make;
  final Directory? _folder;
  final String version;
  HttpClient? _http;

  /// Newest first. A listener hears every request.
  final ValueNotifier<List<Asked>> asked = ValueNotifier([]);
  int _day = 0;
  final Map<String, int> _next = {};
  final Map<String, int> _open = {};
  final Map<String, List<(bool, Completer<void>)>> _waiting = {};
  final Map<String, _Shared> _same = {};
  final Set<HttpClientRequest> _running = {};

  /// Answers that were saved with a region: looked at before anybody is asked, also when "Only offline" is on.
  Future<Uint8List?> Function(Uri uri)? shelf;

  String get agent => 'yfgo/$version (+https://github.com/qa-p1/yfgo)';

  /// Asks for an address. [keep] is how long the answer may be used again without asking. When there is no connection an
  /// old answer is given, with its date.
  ///
  /// [finish] is for small things: what was sent already comes in whole, also when nobody wants it any more. To end it would
  /// close the line to the server, and opening another one takes longer than the rest of the answer.
  Future<Answer> get(
    Uri uri, {
    required Why why,
    Range? range,
    Duration? keep,
    Map<String, String> headers = const {},
    Duration limit = const Duration(seconds: 25),
    Future<void>? cancelled,
    bool follow = true,
    bool finish = false,
  }) {
    // Without [follow] the answer says where it leads in `headers['location']`, and nobody else is asked.
    if (keep == null || !follow) return _ask('GET', uri, why, range, headers, null, limit, cancelled, follow, finish);
    if (shelf != null && range == null) {
      return shelf!(uri).then((b) {
        if (b == null) return _once(uri, why, range, keep, headers, limit, cancelled);
        _note(uri.host, why, 0, true);
        return Answer(200, b, kept: true);
      });
    }
    return _once(uri, why, range, keep, headers, limit, cancelled);
  }

  /// The same address is asked once for all who want it now. It is given up when nobody of them wants it any more.
  Future<Answer> _once(
    Uri uri,
    Why why,
    Range? range,
    Duration keep,
    Map<String, String> headers,
    Duration limit,
    Future<void>? cancelled,
  ) {
    final name = '$uri|${range?.from}-${range?.to}';
    var one = _same[name];
    if (one == null) {
      final mine = one = _Shared();
      _same[name] = mine;
      mine.answer = _kept(name, uri, why, range, keep, headers, limit, mine.nobody.future).whenComplete(() {
        if (identical(_same[name], mine)) _same.remove(name);
      });
    }
    final all = one..wanted += 1;
    if (cancelled == null) return all.answer;
    final gone = Completer<Answer>();
    cancelled.then((_) {
      all.wanted--;
      if (!gone.isCompleted) gone.completeError(AppFailure('stopped', w('Stopped.')));
      if (all.wanted > 0 || all.nobody.isCompleted) return;
      // Whoever wants it from now on asks anew.
      if (identical(_same[name], all)) _same.remove(name);
      all.nobody.complete();
    });
    all.answer.then(
      (a) {
        if (!gone.isCompleted) gone.complete(a);
      },
      onError: (Object e, StackTrace t) {
        if (!gone.isCompleted) gone.completeError(e, t);
      },
    );
    return gone.future;
  }

  int _wrote = 0;

  /// The kept answers take no more than [most] bytes: the ones that were loaded longest ago go first.
  Future<void> tidy([int most = 250 << 20]) async {
    final path = (_folder ?? Folder.folder('kept')).path;
    try {
      await Isolate.run(() => _tidy(path, most));
    } on Object catch (e) {
      Log.warn('net', e);
    }
  }

  /// Sends something. Never kept, never sent twice.
  Future<Answer> send(
    String how,
    Uri uri, {
    required Why why,
    List<int>? body,
    Map<String, String> headers = const {},
    Duration limit = const Duration(seconds: 30),
  }) => _ask(how, uri, why, null, headers, body, limit, null);

  Future<Answer> _kept(
    String name,
    Uri uri,
    Why why,
    Range? range,
    Duration keep,
    Map<String, String> headers,
    Duration limit,
    Future<void> cancelled,
  ) async {
    final f = File('${(_folder ?? Folder.folder('kept')).path}/${_hash(name)}');
    Answer? old;
    try {
      if (await f.exists()) {
        final b = await f.readAsBytes();
        final end = b.indexOf(10);
        final h = jsonDecode(utf8.decode(b.sublist(0, end))) as Map;
        if (h['name'] == name) {
          old = Answer(
            200,
            Uint8List.sublistView(b, end + 1),
            type: h['type'] as String,
            kept: true,
            from: h['when'] as int,
          );
        }
      }
    } on Object {
      old = null; // a damaged one is asked again
    }
    if (old != null && Clock.unix - old.from! < keep.inSeconds) {
      _note(uri.host, why, 0, true);
      return old;
    }
    final Answer a;
    try {
      a = await _ask('GET', uri, why, range, headers, null, limit, cancelled);
    } on Object {
      if (old != null) return old;
      rethrow;
    }
    // A page to read is never what was asked for: it is the word of a Wi-Fi or of a server in trouble.
    if (a.type == 'text/html') return old ?? a;
    if (a.status == 200 || a.status == 206) {
      final head = utf8.encode('${jsonEncode({'name': name, 'type': a.type, 'when': Clock.unix})}\n');
      unawaited(Folder.write(f, [...head, ...a.bytes]).catchError((Object e) => Log.warn('net', e)));
      if (++_wrote % 100 == 50) unawaited(tidy());
      return a;
    }
    return old != null && a.status >= 500 ? old : a;
  }

  Future<Answer> _ask(
    String how,
    Uri uri,
    Why why,
    Range? range,
    Map<String, String> headers,
    List<int>? body,
    Duration limit,
    Future<void>? cancelled, [
    bool follow = true,
    bool finish = false,
  ]) async {
    if (offline()) throw OnlyOffline();
    if (off?.call(why) ?? false) throw SwitchedOff();
    if (uri.scheme != 'https' && !_local(uri.host)) throw AppFailure('net', w('This address is not safe to ask.'));
    final host = uri.host;
    if (Fake.on && !_local(host)) {
      final b = await Fake.answer(uri);
      if (b == null) throw AppFailure('net', w('No connection. What is saved still works.'));
      _note(host, why, b.length, false);
      return Answer(200, b, from: Clock.unix);
    }
    await _turn(host, cancelled, limit, first: why == Why.map);
    HttpClientRequest? request;
    var ended = false, sent = false;
    // Ends it also when the way to the server is only being opened now.
    void end() {
      ended = true;
      request?.abort();
    }

    try {
      if (offline()) throw OnlyOffline();
      final http = _http ??= _make()
        ..connectionTimeout = const Duration(seconds: 12)
        ..idleTimeout = const Duration(seconds: 60)
        ..userAgent = agent
        ..autoUncompress = true
        ..maxConnectionsPerHost = 8;
      Future<Answer> run() async {
        final r = request = await http.openUrl(how, uri);
        if (ended) {
          r.done.ignore();
          r.abort();
          throw AppFailure('stopped', w('Stopped.'));
        }
        _running.add(r);
        r.followRedirects = follow;
        headers.forEach(r.headers.set);
        if (range != null) r.headers.set('range', 'bytes=${range.from}-${range.to}');
        if (body != null) {
          r.contentLength = body.length;
          r.add(body);
        }
        sent = true;
        final a = await r.close();
        final b = BytesBuilder(copy: false);
        await for (final part in a) {
          b.add(part);
        }
        final bytes = b.takeBytes();
        _note(host, why, bytes.length, false);
        _heard = (host, _now);
        if (a.statusCode == 429 || a.statusCode == 503) {
          // It asks us to be slower.
          final wait = int.tryParse(a.headers.value('retry-after') ?? '') ?? 10;
          _next[host] = _now + wait.clamp(1, 120) * 1000;
        }
        return Answer(
          a.statusCode,
          bytes,
          type: a.headers.contentType?.mimeType ?? '',
          from: Clock.unix,
          headers: {
            for (final h in const ['etag', 'last-modified', 'location', 'content-range']) h: ?a.headers.value(h),
          },
        );
      }

      final gone = cancelled?.then<Answer>((_) {
        if (finish && sent) return Completer<Answer>().future; // the answer itself ends it
        end();
        throw AppFailure('stopped', w('Stopped.'));
      });
      // A server closes a line that was quiet for a while. That is seen only when the next question goes over it: then a new one
      // is opened at once. Only what asks is said twice, never what sends something.
      Future<Answer> twice() async {
        try {
          return await run();
        } on HttpException {
          if (how != 'GET' || ended || !sent) rethrow;
          _running.remove(request);
          sent = false;
          return await run();
        }
      }

      final all = gone == null ? twice() : Future.any([twice(), gone]);
      return await all.timeout(
        limit,
        onTimeout: () {
          end();
          throw TimeoutException('slow');
        },
      );
    } on AppFailure {
      rethrow;
    } on Object catch (e) {
      Log.warn('net', '$host ${e.runtimeType}');
      // Another one has just answered, so there is a connection, and it is this one that fails.
      if (e is IOException && _heard.$1 != host && _heard.$1.isNotEmpty && _now - _heard.$2 < 15000) {
        throw AppFailure('net', w('This service does not answer now. Try again in a moment.'));
      }
      throw AppFailure.of(e);
    } finally {
      _running.remove(request);
      _done(host);
    }
  }

  /// Who answered last, and when.
  (String, int) _heard = ('', 0);

  /// How a line that stays open is opened. Tests give their own.
  Future<WebSocket> Function(Uri uri)? line;

  /// A line that stays open, to an open relay. The same rules as for every request.
  Future<WebSocket> openLine(Uri uri, {required Why why}) async {
    if (offline()) throw OnlyOffline();
    if (off?.call(why) ?? false) throw SwitchedOff();
    _note(uri.host, why, 0, false);
    final s =
        await (line?.call(uri) ??
                WebSocket.connect('$uri', headers: {'user-agent': agent}, customClient: _http ??= _make()))
            .timeout(const Duration(seconds: 12));
    s.pingInterval = const Duration(seconds: 25);
    return s;
  }

  /// Bytes that went over a line that stays open.
  void lineSaid(String host, Why why, int bytes) => _note(host, why, bytes, false);

  static bool _local(String host) => host == 'localhost' || host == '127.0.0.1' || host == '::1';
  static int get _now => DateTime.now().millisecondsSinceEpoch;

  /// Waits until this host may be asked again. What nobody wants any more leaves the row, and the next one moves up.
  /// The map on the screen goes [first]: large files never take the last places of a server from it.
  Future<void> _turn(String host, Future<void>? cancelled, Duration limit, {bool first = false}) async {
    final s = Sources.of(host), most = first || s.atOnce < 6 ? s.atOnce : s.atOnce - 3;
    var gone = false;
    Completer<void>? waits;
    cancelled?.then((_) {
      gone = true;
      final row = _waiting[host], i = row?.indexWhere((x) => identical(x.$2, waits)) ?? -1;
      if (i >= 0) row!.removeAt(i).$2.complete();
    });
    while ((_open[host] ?? 0) >= most) {
      final c = waits = Completer<void>();
      final row = _waiting[host] ??= [];
      // Behind the others of its kind.
      final i = first ? row.indexWhere((x) => !x.$1) : -1;
      i < 0 ? row.add((first, c)) : row.insert(i, (first, c));
      await c.future;
      if (gone) break;
    }
    if (gone) {
      // It may have been its turn just now.
      if ((_open[host] ?? 0) < s.atOnce) _wake(host);
      throw AppFailure('stopped', w('Stopped.'));
    }
    final at = _next[host] ?? 0, now = _now;
    final start = at > now ? at : now;
    if (start - now > limit.inMilliseconds) {
      _wake(host);
      throw AppFailure('busy', w('The service is busy. Try again in a minute.'));
    }
    _open[host] = (_open[host] ?? 0) + 1;
    _next[host] = start + s.gap.inMilliseconds;
    if (start == now) return;
    final c = Completer<void>();
    final t = Timer(Duration(milliseconds: start - now), c.complete);
    cancelled?.then((_) {
      t.cancel();
      if (!c.isCompleted) c.complete();
    });
    await c.future;
    if (!gone) return;
    _done(host);
    throw AppFailure('stopped', w('Stopped.'));
  }

  void _done(String host) {
    _open[host] = (_open[host] ?? 1) - 1;
    _wake(host);
  }

  void _wake(String host) {
    final l = _waiting[host];
    if (l != null && l.isNotEmpty) l.removeAt(0).$2.complete();
  }

  /// What was asked today before the app was closed.
  void askedBefore(List<Asked> before) {
    final l = [...asked.value];
    for (final b in before) {
      final i = l.indexWhere((a) => a.host == b.host && a.why == b.why);
      if (i < 0) {
        l.add(b);
      } else {
        l[i]
          ..times += b.times
          ..kept += b.kept
          ..bytes += b.bytes;
      }
    }
    _day = Clock.unix ~/ 86400;
    asked.value = l;
  }

  void _note(String host, Why why, int bytes, bool kept) {
    final day = Clock.unix ~/ 86400;
    final l = day == _day ? [...asked.value] : <Asked>[];
    _day = day;
    final i = l.indexWhere((a) => a.host == host && a.why == why);
    final a = i < 0 ? Asked(host, why) : l.removeAt(i);
    kept ? a.kept++ : a.times++;
    a
      ..bytes += bytes
      ..last = Clock.unix;
    asked.value = [a, ...l];
  }

  /// Ends everything that is open, at once. Used when "Only offline" is switched on.
  void hangUp() {
    for (final r in [..._running]) {
      r.abort();
    }
    _http?.close(force: true);
    _http = null;
  }

  void close() => hangUp();

  /// FNV over the name, twice with different starts: 128 bits are enough for file names.
  static String _hash(String s) {
    var a = BigInt.parse('cbf29ce484222325', radix: 16), b = BigInt.parse('84222325cbf29ce4', radix: 16);
    final p = BigInt.from(0x100000001b3), m = (BigInt.one << 64) - BigInt.one;
    for (final c in utf8.encode(s)) {
      a = ((a ^ BigInt.from(c)) * p) & m;
      b = ((b + BigInt.from(c + 1)) * p) & m;
    }
    return a.toRadixString(16).padLeft(16, '0') + b.toRadixString(16).padLeft(16, '0');
  }
}

/// A place as coarse as weather needs it: about 10 km. What leaves the device is this, never more.
(double, double) rounded(double lon, double lat) => ((lon * 10).roundToDouble() / 10, (lat * 10).roundToDouble() / 10);

/// One request that several want.
class _Shared {
  late final Future<Answer> answer;
  final Completer<void> nobody = Completer();
  int wanted = 0;
}

/// Down to four fifths, so that it is not done again for every new answer.
void _tidy(String path, int most) {
  final d = Directory(path);
  if (!d.existsSync()) return;
  final l = [for (final f in d.listSync().whereType<File>()) (f, f.statSync())]
    ..sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
  var all = l.fold(0, (n, x) => n + x.$2.size);
  if (all <= most) return;
  for (final (f, s) in l) {
    if (all <= most * 4 ~/ 5) return;
    try {
      f.deleteSync();
      all -= s.size;
    } on FileSystemException {
      continue; // gone already
    }
  }
}
