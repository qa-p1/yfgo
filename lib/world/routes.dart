import '../core/entries.dart';
import 'auto.dart';
import 'download.dart';
import 'online.dart';
import 'shelf.dart';

/// The pages, tools and settings of this folder.
final worldPart = PartOfApp(
  start: (ref) {
    ref
      ..read(aheadProvider)
      ..read(shelfProvider)
      ..read(downloadsProvider)
      ..read(autoProvider);
  },
);
