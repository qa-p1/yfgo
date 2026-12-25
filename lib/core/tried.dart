import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'entries.dart';
import 'settings.dart';

/// One thing yfgo does, from `assets/features.json`, which `tool/features.py` makes from `docs/features.md`.
class Feature {
  const Feature(this.id, this.title, this.text, {required this.net});
  final String id, title, text;

  /// 0 needs the internet, 1 works with none, 2 works with none and better with it.
  final int net;
}

class FeatureGroup {
  const FeatureGroup(this.id, this.title, this.list);
  final String id, title;
  final List<Feature> list;
}

final featuresProvider = FutureProvider<List<FeatureGroup>>((ref) async {
  final all = jsonDecode(await rootBundle.loadString('assets/features.json')) as List;
  return [
    for (final g in all.cast<Map<String, Object?>>())
      FeatureGroup(g['id']! as String, g['title']! as String, [
        for (final f in (g['list']! as List).cast<Map<String, Object?>>())
          // What is not finished is not promised.
          if (f['done'] == true)
            Feature(f['id']! as String, f['title']! as String, f['text']! as String, net: f['net']! as int),
      ]),
  ].where((g) => g.list.isNotEmpty).toList();
});

/// "Something new every few days", one small card on the start page, on or off.
const discoverOn = Setting('fun.new', true);

/// Pages that were opened once, for the ticks in "Everything it does". They stay on this device.
const openedPages = Setting<List<String>>('features.opened', []);

/// Remembers that a page was opened.
void pageOpened(Ref ref, String path) {
  final s = ref.read(settingsProvider.notifier), all = s.get(openedPages);
  if (all.contains(path)) return;
  if (ref.read(entriesProvider).any((e) => e.route.split('?').first == path)) s.put(openedPages, [...all, path]);
}

/// The features whose page was opened.
final triedProvider = Provider<Set<String>>((ref) {
  final opened = ref.watch(setting(openedPages)).toSet();
  return {
    for (final e in ref.watch(entriesProvider))
      if (opened.contains(e.route.split('?').first)) ...e.features,
  };
});
