import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../../core/hours.dart';
import '../../core/settings.dart';
import '../../core/spot.dart';
import '../../core/words/words.dart';
import '../kinds.dart';
import '../looks/kind_colours.dart';

/// The sign of a kind on a soft square of its colour.
class KindBadge extends StatelessWidget {
  const KindBadge(this.kind, {super.key, this.size = YfSize.badge});
  final String kind;
  final double size;
  @override
  Widget build(BuildContext context) {
    final p = context.yf, k = Kinds.of(kind);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Color.alphaBlend(k.colour.withValues(alpha: p.isDark ? 0.24 : 0.16), p.surface),
        borderRadius: BorderRadius.circular(size * 0.35),
      ),
      child: Icon(
        k.icon,
        size: size * 0.5,
        color: kindText(k.colour, dark: p.isDark),
      ),
    );
  }
}

/// The two colours of open and closed. Never colour alone: the word is always there.
Color openColour(BuildContext context, {required bool open}) =>
    open ? kindText(kindColour('park', 'park'), dark: context.yf.isDark) : context.yf.warn;

/// A line of a list that does something: a square with a sign, a title, a soft line under it.
class PlainRow extends StatelessWidget {
  const PlainRow({
    super.key,
    required this.lead,
    required this.title,
    this.under,
    this.trailing,
    this.onTap,
    this.onHold,
    this.label,
  });
  final Widget lead;
  final Widget title;
  final Widget? under;

  /// An arrow to the right when null and [onTap] is given.
  final Widget? trailing;
  final VoidCallback? onTap, onHold;
  final String? label;

  static Text titleText(BuildContext context, String s, {int lines = 2}) => Text(
    s,
    maxLines: lines,
    overflow: TextOverflow.ellipsis,
    style: YfType.strong.copyWith(color: context.yf.ink),
  );
  static Text underText(BuildContext context, String s, {int lines = 2}) => Text(
    s,
    maxLines: lines,
    overflow: TextOverflow.ellipsis,
    style: YfType.caption.copyWith(color: context.yf.inkSoft),
  );

  @override
  Widget build(BuildContext context) {
    final row = Container(
      constraints: const BoxConstraints(minHeight: 54),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        spacing: YfSpace.m,
        children: [
          lead,
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [title, ?under],
            ),
          ),
          if (trailing != null)
            trailing!
          else if (onTap != null)
            Icon(
              Directionality.of(context) == TextDirection.rtl ? Ph.caretLeft : Ph.caretRight,
              size: 16,
              color: context.yf.inkFaint,
            ),
        ],
      ),
    );
    if (onTap == null && onHold == null) return MergeSemantics(child: row);
    return YfPress(onTap: onTap, onLongPress: onHold, radius: YfRadii.badge, label: label, child: row);
  }
}

/// One place in a list: its sign, its name with the letters that fit, the kind, how far, and whether it is open. The same
/// everywhere in the app.
class PlaceRow extends ConsumerWidget {
  const PlaceRow(
    this.spot, {
    super.key,
    this.metres,
    this.fits = '',
    this.said,
    this.more,
    this.when,
    this.trailing,
    this.onTap,
    this.onHold,
    this.title,
  });
  final Spot spot;
  final double? metres;

  /// What was typed: shown in the accent colour in the name.
  final String fits;

  /// One more line: "240 m from Khan Market".
  final String? said;

  /// Behind the name: "9 near you".
  final String? more;

  /// When the person is there, if not now.
  final int? when;
  final Widget? trailing;
  final VoidCallback? onTap, onHold;
  final String? title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, a = ref.watch(amountsProvider), about = spot.about;
    final soft = YfType.caption.copyWith(color: p.inkSoft);
    final open = about == null || about.hours.isEmpty
        ? null
        : OpenHours.say(about.hours, about.lon, about.lat, a, when: when);
    final name = title ?? titleOf(spot), kind = Kinds.of(spot.kind);
    final where = spot.kind == 'place' ? spot.street : kind.title;
    final facts = [
      if (where.isNotEmpty && where != name) where,
      if (metres != null) a.way(metres!),
      if (metres == null && spot.area.isNotEmpty) spot.area,
    ].join(', ');
    final i = fits.length < 2 ? -1 : name.toLowerCase().indexOf(fits.toLowerCase());
    return PlainRow(
      lead: KindBadge(spot.kind),
      onTap: onTap,
      onHold: onHold,
      trailing: trailing,
      title: Text.rich(
        TextSpan(
          children: [
            if (i < 0)
              TextSpan(text: name)
            else ...[
              TextSpan(text: name.substring(0, i)),
              TextSpan(
                text: name.substring(i, i + fits.length),
                style: TextStyle(color: p.accentText),
              ),
              TextSpan(text: name.substring(i + fits.length)),
            ],
            if (more != null) TextSpan(text: '  $more', style: soft),
          ],
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: YfType.strong.copyWith(color: p.ink),
      ),
      under: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: facts),
                if (open != null) ...[
                  if (facts.isNotEmpty) const TextSpan(text: ', '),
                  TextSpan(
                    text: open.first,
                    style: TextStyle(
                      color: open.open == null ? p.ink : openColour(context, open: open.open! && !open.soon),
                    ),
                  ),
                  if (open.rest.isNotEmpty) TextSpan(text: ' ${open.rest}'),
                ],
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: soft,
          ),
          if (said != null) Text(said!, maxLines: 2, overflow: TextOverflow.ellipsis, style: soft),
        ],
      ),
    );
  }
}

/// A card with rows in it.
class RowsCard extends StatelessWidget {
  const RowsCard(this.children, {super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => YfCard(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 3, children: children),
  );
}

/// The shape of rows that are on their way.
class RowsComing extends StatelessWidget {
  const RowsComing({super.key, this.rows = 3});
  final int rows;
  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(color: p.raised, borderRadius: BorderRadius.circular(6)),
    );
    return Semantics(
      label: w('Loading'),
      child: RowsCard([
        for (var i = 0; i < rows; i++)
          SizedBox(
            height: 52,
            child: Row(
              spacing: YfSpace.m,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: p.raised, borderRadius: BorderRadius.circular(14)),
                ),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 7,
                  children: [bar(130 - i * 14, 13), bar(90 + i * 10, 10)],
                ),
              ],
            ),
          ),
      ]),
    );
  }
}

/// Says in one calm line what is not there, with something to do about it.
class CalmCard extends StatelessWidget {
  const CalmCard(this.title, {super.key, this.detail, this.icon, this.action, this.onAction});
  final String title;
  final String? detail, action;
  final IconData? icon;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) => YfCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            if (icon != null) Icon(icon, size: 22, color: context.yf.inkSoft),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  PlainRow.titleText(context, title, lines: 4),
                  if (detail != null) PlainRow.underText(context, detail!, lines: 8),
                ],
              ),
            ),
          ],
        ),
        if (action != null) YfQuietButton(label: action!, onTap: onAction),
      ],
    ),
  );
}

/// What the "Open" rows say about the hours when there are none.
String get hoursUnknown => w('Hours are not known.');
