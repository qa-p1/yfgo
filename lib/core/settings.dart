import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import 'fake.dart';
import 'folder.dart';
import 'log.dart';
import 'words/amounts.dart';

/// One setting. Each part of the app writes its own next to where it is used: `const talk = Setting('drive.talk', 'all')`.
/// Values are what JSON has: text, numbers, yes and no, lists and maps of them.
class Setting<T extends Object> {
  const Setting(this.name, this.usual);
  final String name;

  /// The value before anybody touches it.
  final T usual;
}

/// Read one with `ref.watch(setting(talk))`, change it with `ref.read(settingsProvider.notifier).put(talk, 'less')`.
final settingsProvider = NotifierProvider<Settings, Map<String, Object?>>(Settings.new);

ProviderListenable<T> setting<T extends Object>(Setting<T> s) =>
    settingsProvider.select((all) => Settings.read(all, s));

class Settings extends Notifier<Map<String, Object?>> {
  static Map<String, Object?> _first = const {};
  Timer? _save;

  /// Reads the file before the first frame.
  static Future<void> open() async {
    try {
      final f = Folder.file('settings.json');
      _first = f.existsSync() ? (jsonDecode(await f.readAsString()) as Map).cast<String, Object?>() : {};
    } on Object catch (e) {
      Log.warn('settings', e);
      _first = {};
    }
    _first = {..._first, ...Fake.settings};
  }

  /// What was read, for the few things that are needed before there are providers.
  static T early<T extends Object>(Setting<T> s) => read(_first, s);

  static T read<T extends Object>(Map<String, Object?> all, Setting<T> s) {
    final v = all[s.name];
    if (v is T) return v;
    if (s.usual is double && v is num) return v.toDouble() as T;
    if (s.usual is List && v is List) {
      return (s.usual is List<String> ? v.whereType<String>().toList() : v) as T;
    }
    if (s.usual is Map && v is Map) return v.cast<String, Object?>() as T;
    return s.usual;
  }

  @override
  Map<String, Object?> build() {
    ref.onDispose(() => _save?.cancel());
    return _first;
  }

  T get<T extends Object>(Setting<T> s) => read(state, s);

  void put<T extends Object>(Setting<T> s, T value) {
    state = {...state, s.name: value};
    _first = state;
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 200), write);
  }

  void forget(Setting s) {
    state = {...state}..remove(s.name);
    _first = state;
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 200), write);
  }

  Future<void> write() async {
    try {
      await Folder.write(Folder.file('settings.json'), utf8.encode(jsonEncode(state)));
    } on Object catch (e) {
      Log.warn('settings', e);
    }
  }
}

// Those that every part reads.

/// "Only offline": yfgo opens no connection at all.
const onlyOffline = Setting('net.offline', false);

/// `system`, or a code of [Words.languages].
const languageSetting = Setting('words.language', 'system');

/// `system`, `light` or `dark`.
const themeSetting = Setting('look.theme', 'system');

/// `Black and white`, `Coral`, `Leaf` or `Lime`.
const colourSetting = Setting('look.colour', 'Black and white');

/// Empty until the person changes one: then what `Amounts.toJson` gives.
const amountsSetting = Setting<Map<String, Object?>>('words.amounts', {});

final amountsProvider = Provider<Amounts>((ref) {
  final own = ref.watch(setting(amountsSetting));
  if (own.isNotEmpty) return Amounts.fromJson(own);
  final l = PlatformDispatcher.instance.locale;
  return Amounts.usual(l.countryCode ?? '', l.languageCode);
});
