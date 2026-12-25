import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../log.dart';
import 'client.dart';

/// Open relays of Nostr. They pass sealed messages on and cannot read them. Any one of them is enough.
const relayHosts = ['relay.damus.io', 'nos.lol', 'relay.primal.net', 'nostr.mom'];

/// The lines to the relays: what is given goes to all of them, and what is heard comes once.
class Relays {
  Relays(this._client, {this.hosts = relayHosts});
  final YfClient _client;
  final List<String> hosts;
  final Map<String, WebSocket> _open = {};
  final Set<String> _opening = {};
  final Map<String, int> _tries = {};
  final Map<String, Timer> _again = {}, _good = {};

  /// Room and who listens there.
  final Map<String, void Function(String event)> _rooms = {};

  /// Several rooms that belong together are asked for at once: relays allow only a few questions at a time.
  final Map<String, List<String>> _many = {};

  /// The newest message of each room, said again when a relay comes back.
  final Map<String, String> _last = {};
  final Set<String> _heard = {};
  bool _gone = false;

  /// Whether any relay is there now.
  bool get there => _open.isNotEmpty;
  void Function()? changed;

  void listen(String room, void Function(String event) to) {
    _rooms[room] = to;
    for (final s in _open.values) {
      _ask(s, room);
    }
    _all();
  }

  /// The same for several rooms under one [name].
  void listenMany(String name, List<String> rooms, void Function(String event) to) {
    _many[name] = rooms;
    listen(name, to);
  }

  void leave(String room) {
    _rooms.remove(room);
    _last.remove(room);
    _many.remove(room)?.forEach(_last.remove);
    for (final s in _open.values) {
      s.add(jsonEncode(['CLOSE', room]));
    }
    if (_rooms.isEmpty) _hang();
  }

  /// Gives a sealed message to all relays, those that are away included, when they come back.
  void give(String room, String event) {
    final text = '["EVENT",$event]';
    _last[room] = text;
    for (final MapEntry(:key, :value) in _open.entries) {
      value.add(text);
      _client.lineSaid(key, Why.together, text.length);
    }
    _all();
  }

  void _ask(WebSocket s, String room) => s.add(
    jsonEncode([
      'REQ',
      room,
      {
        'kinds': [30078],
        '#d': _many[room] ?? [room],
      },
    ]),
  );

  void _all() {
    if (_gone || _rooms.isEmpty) return;
    for (final h in hosts) {
      if (!_open.containsKey(h) && !_opening.contains(h) && !_again.containsKey(h)) _connect(h);
    }
  }

  Future<void> _connect(String h) async {
    _opening.add(h);
    try {
      final s = await _client.openLine(
        Uri(scheme: 'wss', host: h),
        why: Why.together,
      );
      _opening.remove(h);
      if (_gone || _rooms.isEmpty) return unawaited(s.close());
      _open[h] = s;
      s.listen(_said, onDone: () => _lost(h, s), onError: (Object _) => _lost(h, s), cancelOnError: true);
      for (final r in _rooms.keys) {
        _ask(s, r);
      }
      _last.values.forEach(s.add);
      changed?.call();
      // It stayed for a while, so it is a good one.
      _good[h]?.cancel();
      _good[h] = Timer(const Duration(seconds: 30), () => _tries.remove(h));
    } on Object catch (e) {
      _opening.remove(h);
      Log.say('relay', '$h ${e.runtimeType}');
      _later(h);
    }
  }

  void _lost(String h, WebSocket s) {
    if (_open[h] != s) return;
    _open.remove(h);
    _good.remove(h)?.cancel();
    changed?.call();
    _later(h);
  }

  void _later(String h) {
    if (_gone || _rooms.isEmpty) return;
    final n = _tries[h] = (_tries[h] ?? 0) + 1;
    _again[h]?.cancel();
    _again[h] = Timer(Duration(seconds: math.min(120, 2 << math.min(n, 6))), () {
      _again.remove(h);
      _all();
    });
  }

  void _said(Object? x) {
    if (x is! String || x.length > 200000) return;
    try {
      final l = jsonDecode(x);
      if (l is! List || l.length < 3 || l[0] != 'EVENT' || l[2] is! Map) return;
      final e = l[2] as Map, id = '${e['id']}', to = _rooms[l[1]];
      // Four relays say the same four times.
      if (to == null || !_heard.add(id)) return;
      if (_heard.length > 4000) _heard.clear();
      to(jsonEncode(e));
    } on FormatException {
      return;
    }
  }

  void _hang() {
    for (final t in [..._again.values, ..._good.values]) {
      t.cancel();
    }
    _again.clear();
    _good.clear();
    final l = [..._open.values];
    _open.clear();
    for (final s in l) {
      s.close().ignore();
    }
    changed?.call();
  }

  void close() {
    _gone = true;
    _rooms.clear();
    _many.clear();
    _hang();
  }
}
