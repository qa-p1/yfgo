import '../core/entries.dart';
import 'online.dart';

/// The pages, tools and settings of this folder.
final worldPart = PartOfApp(
  start: (ref) {
    ref.read(aheadProvider);
  },
);
