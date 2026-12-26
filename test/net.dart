import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:yfgo/core/net/client.dart';
import 'package:yfgo/core/net/line.dart';

/// Answers to requests in tests, by the start of the address. What has none is not found (404). Nothing is ever asked for real.
class FakeNet {
  FakeNet([this.answers = const {}]);

  /// The start of an address without `https://`, and a text, bytes, a file (`File`), or a function of the request.
  final Map<String, Object> answers;
  final List<FakeAsk> asked = [];
  bool offline = false;

  /// How long each answer takes, and before it the way to the server.
  Duration wait = Duration.zero, connect = Duration.zero;

  /// How many requests were ended from this side after they were sent, and how many of the next ones find a line that the server
  /// has closed meanwhile.
  int aborted = 0, stale = 0;
  bool dead = false;

  Override get override => clientProvider.overrideWith((ref) {
    final c = YfClient(offline: () => offline, make: () => _Http(this));
    ref.onDispose(c.close);
    return c;
  });
  HttpClient http() => _Http(this);
  YfClient client(Directory folder) => YfClient(offline: () => offline, make: () => _Http(this), folder: folder);

  Future<(int, List<int>, Map<String, String>)> _answer(FakeAsk a) async {
    asked.add(a);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    if (dead) throw const SocketException('no connection');
    final at = a.uri.toString().replaceFirst('https://', '');
    final k = answers.keys.where(at.startsWith).fold('', (x, y) => y.length > x.length ? y : x);
    var v = answers[k];
    if (v is Function) v = await (v as dynamic)(a);
    return switch (v) {
      null => (404, <int>[], <String, String>{}),
      final (int, List<int>, Map<String, String>) x => x,
      final String s => (200, utf8.encode(s), {'content-type': 'application/json'}),
      final List<int> b => _part(b, a),
      final File f => _part(await f.readAsBytes(), a),
      final int code => (code, <int>[], <String, String>{}),
      _ => (200, utf8.encode(jsonEncode(v)), {'content-type': 'application/json'}),
    };
  }

  static (int, List<int>, Map<String, String>) _part(List<int> b, FakeAsk a) {
    final r = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(a.headers['range'] ?? '');
    if (r == null) return (200, b, const {});
    final from = int.parse(r[1]!), to = int.parse(r[2]!);
    if (from >= b.length) return (416, const [], const {});
    final end = to + 1 > b.length ? b.length : to + 1;
    return (206, b.sublist(from, end), {'content-range': 'bytes $from-${end - 1}/${b.length}'});
  }
}

class FakeAsk {
  FakeAsk(this.how, this.uri);
  final String how;
  final Uri uri;
  final Map<String, String> headers = {};
  final BytesBuilder body = BytesBuilder();
}

class _Http implements HttpClient {
  _Http(this.net);
  final FakeNet net;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    if (net.connect > Duration.zero) await Future<void>.delayed(net.connect);
    return _Request(net, FakeAsk(method, url));
  }

  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Request implements HttpClientRequest {
  _Request(this.net, this.ask);
  final FakeNet net;
  final FakeAsk ask;
  final Completer<HttpClientResponse> _gone = Completer();
  @override
  late final HttpHeaders headers = _Headers(ask.headers);
  @override
  void add(List<int> data) => ask.body.add(data);
  @override
  void abort([Object? exception, StackTrace? stackTrace]) {
    if (_gone.isCompleted) return;
    if (_sent) net.aborted++;
    _gone.completeError(const HttpException('aborted'));
  }

  bool _sent = false;
  @override
  Future<HttpClientResponse> get done => _gone.future;

  @override
  Future<HttpClientResponse> close() {
    _gone.future.ignore();
    if (_gone.isCompleted) return _gone.future;
    _sent = true;
    if (net.stale > 0) {
      net.stale--;
      return Future.error(const HttpException('Connection closed before full header was received'));
    }
    return Future.any([net._answer(ask).then((a) => _Response(a.$1, a.$2, a.$3)), _gone.future]);
  }

  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Headers implements HttpHeaders {
  _Headers(this.all);
  final Map<String, String> all;
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) => all[name.toLowerCase()] = '$value';
  @override
  String? value(String name) => all[name.toLowerCase()];
  @override
  ContentType? get contentType => all['content-type'] == null ? null : ContentType.parse(all['content-type']!);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.statusCode, this.bytes, Map<String, String> h) : headers = _Headers({...h});
  final List<int> bytes;
  @override
  final int statusCode;
  @override
  final HttpHeaders headers;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      Stream<List<int>>.value(Uint8List.fromList(bytes))
          .listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

/// Wi-Fi all the time: a test has no system to ask.
class FreeLine extends LineNow {
  FreeLine([this.line = Line.free]);
  final Line line;
  @override
  Line build() => line;
}
