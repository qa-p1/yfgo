import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/kinds.dart';
import '../map/yf_map.dart';
import '../search/search.dart';

/// Something that a key does and that has no page.
class DeskDeed {
  const DeskDeed(this.title, this.icon, this.keys, this.run);
  final String title, keys;
  final IconData icon;
  final VoidCallback run;
}

class _Row {
  const _Row(this.icon, this.title, this.detail, this.run, {this.fit = 0});
  final IconData icon;
  final String title, detail;
  final VoidCallback run;
  final double fit;
}

/// How well a name fits what is typed: 0 not at all, 3 it begins with it.
double nameFit(String name, String other, String asked) {
  final n = name.toLowerCase(), q = asked.toLowerCase().trim();
  if (q.isEmpty) return 0;
  if (n == q) return 4;
  if (n.startsWith(q)) return 3;
  if (n.split(RegExp(r'\s+')).any((x) => x.startsWith(q))) return 2;
  final all = '$n ${other.toLowerCase()}'.split(RegExp(r'\s+'));
  return q.split(RegExp(r'\s+')).every((x) => all.any((y) => y.startsWith(x))) ? 1 : 0;
}

/// Ctrl K: one field for a place, a page or a tool. The arrows choose, Return opens.
class CommandField extends ConsumerStatefulWidget {
  const CommandField({super.key, required this.deeds});
  final List<DeskDeed> deeds;

  static bool _isOpen = false;
  static Future<void> open(BuildContext context, List<DeskDeed> deeds) async {
    if (_isOpen) return;
    _isOpen = true;
    try {
      await showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: w('Close'),
        barrierColor: context.yf.bg.withValues(alpha: 0.6),
        transitionDuration: const Duration(milliseconds: 130),
        transitionBuilder: (context, a, _, child) => FadeTransition(
          opacity: a,
          child: ScaleTransition(scale: Tween(begin: 0.98, end: 1.0).animate(a), child: child),
        ),
        pageBuilder: (context, _, _) => CommandField(deeds: deeds),
      );
    } finally {
      _isOpen = false;
    }
  }

  @override
  ConsumerState<CommandField> createState() => _CommandFieldState();
}

class _CommandFieldState extends ConsumerState<CommandField> {
  final _text = TextEditingController(), _scroll = ScrollController();
  List<Spot> _found = const [];
  Timer? _wait;
  int _on = 0, _turn = 0;

  @override
  void dispose() {
    _wait?.cancel();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _typed(String t) {
    setState(() => _on = 0);
    _wait?.cancel();
    final turn = ++_turn;
    if (t.trim().length < 2) {
      setState(() => _found = const []);
      return;
    }
    _wait = Timer(const Duration(milliseconds: 160), () async {
      final box = ProviderScope.containerOf(context, listen: false);
      final l = await Search.find(box, t.trim(), most: 6);
      if (mounted && turn == _turn) setState(() => _found = l);
    });
  }

  void _run(_Row r) {
    Navigator.of(context).pop();
    r.run();
  }

  List<_Row> _rows() {
    final q = _text.text.trim(), router = GoRouter.of(context), a = ref.watch(amountsProvider);
    final from = ref.read(meProvider).at ?? ref.read(mapProvider).middle;
    void place(Spot s) => router.push('/place', extra: s);
    final out = <_Row>[
      for (final d in widget.deeds)
        if (q.isEmpty || nameFit(w(d.title), d.title, q) > 0)
          _Row(d.icon, w(d.title), d.keys, d.run, fit: q.isEmpty ? 0 : nameFit(w(d.title), d.title, q)),
      if (q.isEmpty)
        for (final r in ref.watch(recentsProvider).where((r) => r.spot != null).take(4))
          _Row(Kinds.of(r.spot!.kind).icon, r.spot!.title, w('Opened before'), () => place(r.spot!), fit: 1)
      else ...[
        for (final e in ref.watch(entriesProvider))
          if (nameFit(w(e.title), '${e.title} ${e.words}', q) case final f when f > 0)
            _Row(e.icon, w(e.title), w('Opens a page'), () => router.push(e.route), fit: f),
        for (final y in ref.watch(yourPlacesProvider))
          if (nameFit(y.title, '${y.spot.title} ${w(y.role)}', q) case final f when f > 0)
            _Row(Ph.bookmarkSimple, y.title, w('Yours'), () => place(y.spot), fit: f + 0.5),
      ],
    ]..sort((a, b) => b.fit.compareTo(a.fit));
    final best = out.take(6).toList();
    return [
      ...best,
      if (q.isNotEmpty) ...[
        for (final s in _found)
          if (!best.any((r) => r.title == s.title && r.detail == w('Yours')))
            _Row(
              Kinds.of(s.kind).icon,
              s.title,
              [Kinds.of(s.kind).title, if (s.area.isNotEmpty) s.area, a.way(metresBetween(from, s.at))].join(', '),
              () => place(s),
            ),
        _Row(
          Ph.magnifyingGlass,
          w('Search for {words}', {'words': q}),
          '',
          () => router.push('/search?q=${Uri.encodeQueryComponent(q)}'),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, rows = _rows(), on = _on.clamp(0, rows.isEmpty ? 0 : rows.length - 1);
    void move(int by) {
      if (rows.isEmpty) return;
      setState(() => _on = (on + by) % rows.length);
      final y = _on * 54.0;
      if (_scroll.hasClients && (y < _scroll.offset || y + 54 > _scroll.offset + _scroll.position.viewportDimension)) {
        _scroll.jumpTo((y - 108).clamp(0, _scroll.position.maxScrollExtent));
      }
    }

    return SafeArea(
      child: Align(
        alignment: const Alignment(0, -0.55),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560, maxHeight: 520),
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.arrowDown): () => move(1),
                const SingleActivator(LogicalKeyboardKey.arrowUp): () => move(-1),
              },
              child: Material(
                color: p.surface,
                borderRadius: BorderRadius.circular(YfRadii.card),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(10),
                      child: YfField(
                        controller: _text,
                        hint: w('A place, a page or a tool'),
                        icon: Ph.magnifyingGlass,
                        autofocus: true,
                        onChanged: _typed,
                        onSubmitted: (_) => rows.isEmpty ? null : _run(rows[on]),
                      ),
                    ),
                    Flexible(
                      child: ListView.builder(
                        controller: _scroll,
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                        itemExtent: 54,
                        itemCount: rows.length,
                        itemBuilder: (context, i) => Semantics(
                          selected: i == on,
                          child: YfPress(
                            onTap: () => _run(rows[i]),
                            radius: 14,
                            color: i == on ? p.raised : null,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              child: Row(
                                spacing: 12,
                                children: [
                                  Icon(rows[i].icon, size: 20, color: p.inkSoft),
                                  Expanded(
                                    child: Text(
                                      rows[i].title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: YfType.strong.copyWith(color: p.ink),
                                    ),
                                  ),
                                  Flexible(
                                    child: Text(
                                      rows[i].detail,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: YfType.caption.copyWith(color: p.inkSoft),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
