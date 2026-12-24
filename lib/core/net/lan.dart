import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../errors.dart';
import '../log.dart';
import '../words/words.dart';

/// Two devices beside each other, over the same Wi-Fi, with no internet and nobody between them. It begins only when a person
/// starts it, so it also works while "Only offline" is on.

/// Gives some files to whoever has the code. Ends when the page is closed.
class LanGive {
  LanGive._(this._server, this.address, this.code, this._files, this.about);
  final HttpServer _server;

  /// Where this device is, such as `192.168.1.20:40112`.
  final String address;

  /// Six digits that the other person types when there is no camera.
  final String code;
  final Map<String, File> _files;
  final Map<String, Object?> about;

  /// Bytes that went out, and how many devices asked.
  final StreamController<int> _sent = StreamController.broadcast();
  Stream<int> get sent => _sent.stream;
  int bytes = 0, _wrong = 0;

  Uri get link => Uri.parse('http://$address/$code');

  /// [about] says what it is. [files] are given by their names, nothing else of this device can be asked for.
  static Future<LanGive> open(Map<String, Object?> about, Map<String, File> files, {String? host}) async {
    final own = host ?? await lanAddress();
    if (own == null) {
      throw AppFailure('lan', w('This device is in no Wi-Fi. Join the same one, or open a hotspot on one of the two.'));
    }
    final s = await HttpServer.bind(InternetAddress(own), 0);
    final code = '${Random.secure().nextInt(900000) + 100000}';
    final g = LanGive._(s, '$own:${s.port}', code, files, about);
    s.listen((r) => unawaited(g._answer(r)), onError: (Object e) => Log.warn('lan', e));
    return g;
  }

  Future<void> _answer(HttpRequest r) async {
    final a = r.response, p = r.uri.pathSegments;
    try {
      if (p.isEmpty || p.first != code) {
        // Somebody who guesses is slowed down, and stopped after ten times.
        if (++_wrong > 10) return await close();
        await Future<void>.delayed(const Duration(seconds: 1));
        a.statusCode = 403;
        return;
      }
      if (p.length == 1) {
        a.headers.contentType = ContentType.json;
        a.write(jsonEncode(about));
        return;
      }
      final f = _files[p[1]];
      if (p.length != 2 || f == null) {
        a.statusCode = 404;
        return;
      }
      final all = await f.length(), m = RegExp(r'^bytes=(\d+)-(\d+)?$').firstMatch(r.headers.value('range') ?? '');
      final from = m == null ? 0 : int.parse(m[1]!), to = m?[2] == null ? all : min(all, int.parse(m![2]!) + 1);
      if (from > to || from > all) {
        a.statusCode = 416;
        return;
      }
      a
        ..statusCode = m == null ? 200 : 206
        ..contentLength = to - from
        ..headers.set('content-range', 'bytes $from-${to - 1}/$all');
      await for (final b in f.openRead(from, to)) {
        a.add(b);
        await a.flush();
        bytes += b.length;
        if (!_sent.isClosed) _sent.add(bytes);
      }
    } on Object catch (e) {
      Log.say('lan', '${e.runtimeType}');
    } finally {
      try {
        await a.close();
      } on Object {
        // the other one went away
      }
    }
  }

  Future<void> close() async {
    await _server.close(force: true);
    await _sent.close();
  }
}

/// Reads from a device beside this one. It refuses every address that is not in the same house.
class LanTake {
  LanTake(this.link) {
    if (link.scheme != 'http' || !isLan(link.host)) {
      throw AppFailure('lan', w('This is no address of a device near you.'));
    }
  }

  /// `http://192.168.1.20:40112/123456`
  final Uri link;
  final _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..findProxy = (_) => 'DIRECT';
  bool _gone = false;

  Future<HttpClientResponse> _ask(String path, [String? range]) async {
    if (_gone) throw AppFailure('stopped', w('Stopped.'));
    final r = await _http.getUrl(link.replace(path: '${link.path}$path'));
    r.followRedirects = false;
    if (range != null) r.headers.set('range', range);
    return r.close();
  }

  Future<Map<String, Object?>> about() async {
    try {
      final a = await _ask('');
      if (a.statusCode != 200) throw AppFailure('code', w('The code is not right.'));
      final b = await _all(a, 1 << 20);
      return (jsonDecode(utf8.decode(b)) as Map).cast<String, Object?>();
    } on AppFailure {
      rethrow;
    } on Object catch (e) {
      Log.say('lan', '${e.runtimeType}');
      throw AppFailure('lan', w('The other device does not answer. Are both in the same Wi-Fi?'));
    }
  }

  static Future<Uint8List> _all(HttpClientResponse a, int most) async {
    final b = BytesBuilder(copy: false);
    await for (final p in a) {
      b.add(p);
      if (b.length > most) throw AppFailure('broken', w('This is too large.'));
    }
    return b.takeBytes();
  }

  /// Loads a file. What is there already from an earlier try is not loaded again.
  Future<void> file(String name, File to, int size, void Function(int done) tell) async {
    await to.parent.create(recursive: true);
    var have = await to.exists() ? await to.length() : 0;
    if (have > size) {
      await to.delete();
      have = 0;
    }
    tell(have);
    if (have == size) return;
    final a = await _ask('/$name', 'bytes=$have-');
    if (a.statusCode != 206) throw AppFailure('lan', w('The other device stopped giving.'));
    final out = to.openWrite(mode: FileMode.append);
    try {
      await for (final b in a) {
        if (_gone) throw AppFailure('stopped', w('Stopped.'));
        have += b.length;
        if (have > size) throw AppFailure('broken', w('This is too large.'));
        out.add(b);
        tell(have);
      }
      await out.flush();
    } on AppFailure {
      rethrow;
    } on Object catch (e) {
      throw e is FileSystemException
          ? AppFailure.of(e)
          : AppFailure('lan', w('The other device went away. Try again: it goes on where it was.'));
    } finally {
      await out.close();
    }
    if (have != size) throw AppFailure('lan', w('The other device went away. Try again: it goes on where it was.'));
  }

  void close() {
    _gone = true;
    _http.close(force: true);
  }
}

/// An address that only devices in the same house have.
bool isLan(String host) {
  final a = InternetAddress.tryParse(host);
  if (a == null || a.type != InternetAddressType.IPv4) return false;
  final b = a.rawAddress;
  return b[0] == 10 ||
      b[0] == 192 && b[1] == 168 ||
      b[0] == 172 && b[1] >= 16 && b[1] < 32 ||
      b[0] == 169 && b[1] == 254 ||
      b[0] == 127;
}

/// The address of this device in its Wi-Fi, null when it is in none.
Future<String?> lanAddress() async {
  final l = <(int, String)>[];
  for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
    final n = i.name.toLowerCase();
    if (RegExp('docker|veth|virbr|vmnet|tun|tap|rmnet|pdp_ip').hasMatch(n)) continue;
    for (final a in i.addresses) {
      if (a.isLoopback || !isLan(a.address)) continue;
      // Wi-Fi first, then a hotspot of this phone, then a cable.
      l.add((RegExp('wl|wi-?fi|en0|ap|swlan').hasMatch(n) ? 0 : 1, a.address));
    }
  }
  l.sort((a, b) => a.$1.compareTo(b.$1));
  return l.firstOrNull?.$2;
}
