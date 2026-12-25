import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A relay of Nostr in this test: it keeps the newest of each writer and room, and tells who listens.
class Relay {
  final kept = <String, Map<String, Object?>>{};
  final lines = <RelayLine>[];
  bool dead = false;
  int came = 0;

  WebSocket open() {
    if (dead) throw const SocketException('gone');
    final l = RelayLine(this);
    lines.add(l);
    return l;
  }

  void take(RelayLine from, String text) {
    final m = jsonDecode(text) as List;
    if (m[0] == 'EVENT') {
      came++;
      final e = (m[1] as Map).cast<String, Object?>();
      final room = ((e['tags']! as List).first as List)[1] as String;
      kept['$room ${e['pubkey']}'] = e;
      for (final l in lines) {
        l.rooms.forEach((name, all) => all.contains(room) ? l.hear(['EVENT', name, e]) : null);
      }
    } else if (m[0] == 'REQ') {
      final all = {...((m[2] as Map)['#d'] as List).cast<String>()};
      from.rooms['${m[1]}'] = all;
      kept.forEach((k, e) => all.contains(k.split(' ').first) ? from.hear(['EVENT', m[1], e]) : null);
      from.hear(['EOSE', m[1]]);
    } else {
      from.rooms.remove(m[1]);
    }
  }
}

class RelayLine extends Stream<dynamic> implements WebSocket {
  RelayLine(this.relay);
  final Relay relay;
  final rooms = <String, Set<String>>{};
  final _out = StreamController<dynamic>();
  void hear(Object x) => _out.isClosed ? null : _out.add(jsonEncode(x));
  @override
  Duration? pingInterval;
  @override
  void add(dynamic data) => relay.take(this, data as String);
  @override
  Future<dynamic> close([int? code, String? reason]) async {
    relay.lines.remove(this);
    if (!_out.isClosed) unawaited(_out.close());
  }

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _out.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}
