import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/about.dart';
import '../core/bridge/api/area.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/leave.dart';
import '../core/open.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import 'download.dart';
import 'far.dart';
import 'hand.dart';
import 'offline_page.dart';
import 'offline_words.dart';
import 'regions.dart';
import 'save_page.dart';
import 'update.dart';

/// One saved region: what it holds, how old it is, and everything that can be done with it.
class RegionPage extends ConsumerStatefulWidget {
  const RegionPage({super.key, required this.id});
  final String id;
  @override
  ConsumerState<RegionPage> createState() => _RegionPageState();
}

class _RegionPageState extends ConsumerState<RegionPage> with OnMap, Once {
  final _name = TextEditingController();
  String? _busy;

  Region? get _region => ref.read(regionsProvider).where((r) => r.id == widget.id).firstOrNull;

  @override
  void initState() {
    super.initState();
    _name.text = _region?.name ?? '';
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['area'];

  @override
  void drawOnMap() {
    final r = _region;
    if (r == null) return;
    try {
      final s = YfShape.fromJson(text: r.shape), b = s.bounds();
      hands.shape('area', s.rings(), filled: 0.12, edge: 3);
      if (b != null) hands.fit([(b.west, b.south), (b.east, b.north)]);
    } on Object {
      return;
    }
  }

  Future<void> _do(String what, Future<void> Function() f) async {
    setState(() => _busy = what);
    try {
      await f();
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _remove(Region r) => once(() async {
    final a = ref.read(amountsProvider);
    final yes = await showYfSheet<bool>(
      context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(
            w('Remove {name}?', {'name': r.name.isEmpty ? w('My area') : r.name}),
            style: YfType.title.copyWith(color: context.yf.ink),
          ),
          Text(
            w('It frees {n}. Your saved places stay.', {'n': a.bytes(r.size)}),
            style: YfType.body.copyWith(color: context.yf.inkSoft),
          ),
          YfPrimaryButton(icon: Ph.trash, label: w('Remove it'), onTap: () => leave(context, true)),
          YfQuietButton(label: w('Keep it'), onTap: () => leave(context, false)),
        ],
      ),
    );
    if (!(yes ?? false) || !mounted) return;
    leave(context);
    await ref.read(downloadsProvider.notifier).remove(r);
  });

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(amountsProvider), p = context.yf;
    final r = ref.watch(regionsProvider).where((r) => r.id == widget.id).firstOrNull;
    final l = ref.watch(downloadsProvider).where((l) => l.wish.id == widget.id).firstOrNull;
    if (r == null) {
      return MapPage(
        head: PageTop(w('Offline maps')),
        children: [
          if (l != null)
            RowsCard([LoadingRow(l)])
          else
            CalmCard(w('This map is not here any more.'), icon: Ph.mapTrifold),
        ],
      );
    }
    final world = ref.watch(worldListProvider).value;
    final newer = world != null && isNewer(world, r);
    final d = ref.read(downloadsProvider.notifier);
    return MapPage(
      head: PageTop(r.name.isEmpty ? w('My area') : r.name),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 4,
          children: [
            Text(a.bytes(r.size), style: YfType.display.copyWith(color: p.ink)),
            Text(
              newer
                  ? w('Data of {day}. There is newer data.', {'day': a.day(r.made)})
                  : w('Data of {day}', {'day': a.day(r.made)}),
              style: YfType.body.copyWith(color: p.inkSoft),
            ),
          ],
        ),
        if (l != null) RowsCard([LoadingRow(l, there: true)]),
        if (l == null && newer)
          YfPrimaryButton(icon: Ph.arrowsClockwise, label: w('Load the new data'), onTap: () => d.start(updateOf(r))),
        if (_busy != null)
          YfCard(
            child: Text(_busy!, style: YfType.strong.copyWith(color: p.ink)),
          ),
        YfField(
          controller: _name,
          hint: w('A name for it'),
          icon: Ph.pencilSimple,
          onPage: true,
          onSubmitted: (v) => d.rename(r, v.trim()),
        ),
        RowsCard([
          for (final part in shownParts)
            if (r.parts[part] case final n?)
              YfRow(
                icon: partSay(part).$3,
                title: partSay(part).$1,
                detail: partSay(part).$2,
                trailing: Text(a.bytes(n), style: YfType.numberSmall.copyWith(fontSize: 14, color: p.inkSoft)),
              ),
          YfRow(
            icon: Ph.slidersHorizontal,
            title: w('Change what it holds'),
            detail: w('Add heights, stories, timetables, or take some away'),
            onTap: () => context.push(
              '/offline/save',
              extra: SaveAsk(shape: r.shape, name: r.name, region: r),
            ),
          ),
        ]),
        RowsCard([
          YfRow(
            icon: Ph.devices,
            title: w('Give it to a friend'),
            detail: w('Over the same Wi-Fi, without internet'),
            onTap: () => context.push('/offline/give/${r.id}'),
          ),
          YfRow(
            icon: Ph.fileArrowUp,
            title: w('Save it as one file'),
            detail: w('For a stick, a cable, AirDrop or Quick Share'),
            onTap: () => _do(w('Making the file'), () async {
              final f = await packRegion(await d.own(r));
              try {
                if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
                  await handOver(files: [f.path]);
                } else {
                  final to = await FilePicker.getDirectoryPath();
                  if (to != null) await f.copy('$to/${f.uri.pathSegments.last}');
                }
              } finally {
                await f.delete(); // as large as the region: never left behind
              }
            }),
          ),
          YfRow(
            icon: Ph.folderOpen,
            title: w('Move it'),
            detail: folderSay(r.folder.parent.path),
            onTap: () async {
              final to = await showYfSheet<String>(context, builder: (context) => const _ChooseFolder());
              if (to == null || !mounted) return;
              await _do(w('Moving'), () => d.move(r, Directory(to), (_) {}));
            },
          ),
        ]),
        YfQuietButton(icon: Ph.trash, label: w('Remove from this device'), onPage: true, onTap: () => _remove(r)),
      ],
    );
  }
}

/// "This device", "Memory card", or the folder itself.
String folderSay(String path) {
  if (path == '${Folder.root.path}/regions') return w('This device');
  if (Platform.isAndroid) return w('Memory card');
  return path;
}

/// Folders where maps can lie: the app's own, those that were added, and the memory cards of a phone.
final foldersProvider = FutureProvider.autoDispose<List<String>>((ref) async {
  final own = ref.watch(setting(regionFolders)), out = [Folder.folder('regions').path, ...own];
  if (Platform.isAndroid) {
    try {
      final l = await getExternalStorageDirectories() ?? const [];
      // The first one is in the phone itself.
      for (final d in l.skip(1)) {
        final f = '${d.path}/regions';
        if (!out.contains(f)) out.add(f);
      }
    } on Object {
      return out;
    }
  }
  return out;
});

class _ChooseFolder extends ConsumerWidget {
  const _ChooseFolder();
  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      Text(w('Move it to'), style: YfType.title.copyWith(color: context.yf.ink)),
      for (final f in ref.watch(foldersProvider).value ?? const <String>[])
        YfRow(icon: Ph.folder, title: folderSay(f), onTap: () => leave(context, f)),
      if (!Platform.isAndroid && !Platform.isIOS)
        YfQuietButton(
          icon: Ph.folderPlus,
          label: w('Another folder'),
          onTap: () async {
            final f = await fromDevice(context, () => addFolder(ref));
            if (f != null && context.mounted) leave(context, f);
          },
        ),
    ],
  );
}

/// Lets the person choose a folder on another disk. Null when they went back, or nothing can be written there.
Future<String?> addFolder(WidgetRef ref) async {
  final s = ref.read(settingsProvider.notifier);
  final d = await FilePicker.getDirectoryPath();
  if (d == null) return null;
  final to = Directory('$d/yfgo maps');
  await to.create(recursive: true);
  final l = s.get(regionFolders);
  if (!l.contains(to.path)) s.put(regionFolders, [...l, to.path]);
  return to.path;
}

/// Where maps are kept, and where new ones go.
class FoldersPage extends ConsumerWidget {
  const FoldersPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(amountsProvider), s = ref.read(settingsProvider.notifier);
    final home = ref.watch(setting(regionHome)), first = Folder.folder('regions').path;
    final now = home.isEmpty ? first : home, regions = ref.watch(regionsProvider);
    final folders = ref.watch(foldersProvider).value ?? [first];
    return MapPage(
      head: PageTop(w('Where maps are kept')),
      children: [
        Text(w('New maps go to the one with the mark.'), style: YfType.body.copyWith(color: context.yf.inkSoft)),
        RowsCard([
          for (final f in folders)
            PlainRow(
              lead: YfBadge(f == first ? Ph.deviceMobile : Ph.hardDrive),
              title: PlainRow.titleText(context, folderSay(f)),
              under: PlainRow.underText(context, _what(a, f, regions)),
              trailing: f == now
                  ? Icon(Ph.checkCircle, color: context.yf.accent, semanticLabel: w('Chosen'))
                  : const SizedBox.shrink(),
              onTap: Directory(f).parent.existsSync() ? () => s.put(regionHome, f == first ? '' : f) : null,
            ),
        ]),
        if (!Platform.isAndroid && !Platform.isIOS)
          YfQuietButton(
            icon: Ph.folderPlus,
            label: w('Add a folder on another disk'),
            onPage: true,
            onTap: () async {
              final regions = ref.read(regionsProvider.notifier);
              if (await fromDevice(context, () => addFolder(ref)) != null) await regions.again();
            },
          ),
        if (Platform.isAndroid && folders.length == 1)
          CalmCard(w('Put a memory card into the phone, and it is shown here.'), icon: Ph.simCard),
      ],
    );
  }

  String _what(Amounts a, String f, List<Region> all) {
    final l = all.where((r) => r.folder.parent.path == f).toList(),
        free = Directory(f).existsSync() ? yfFreeSpace(folder: f) : null;
    return [
      if (!Directory(f).existsSync() && !Directory(f).parent.existsSync())
        w('Not connected now')
      else
        wn(l.length, '{n} map', '{n} maps'),
      if (l.isNotEmpty) a.bytes(l.fold<int>(0, (s, r) => s + r.size)),
      if (free != null) w('{n} free', {'n': a.bytes(free.free)}),
    ].join(', ');
  }
}
