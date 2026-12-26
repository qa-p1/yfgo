import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show showLicensePage;
import 'package:yf_kit/yf_kit.dart';

import '../core/log.dart';
import '../core/net/client.dart';
import '../core/open.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';

/// What yfgo is, which version it is, and where its parts and its code are.
class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  /// The code that this file was made of, so that two builds of one version can be told apart. Empty when it was built by hand.
  static const _build = String.fromEnvironment('YFGO_BUILD');
  static const _home = 'https://github.com/qa-p1/yfgo';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, short = _build.length > 7 ? _build.substring(0, 7) : _build;
    final version = [ref.watch(clientProvider).version, if (short.isNotEmpty) short].join(', ');
    void out(String to) => openOut(context, to);
    Widget row(IconData icon, String title, String? under, VoidCallback then) => PlainRow(
      lead: YfBadge(icon),
      title: PlainRow.titleText(context, title),
      under: under == null ? null : PlainRow.underText(context, under),
      onTap: then,
    );
    return MapPage(
      head: PageTop(w('About yfgo')),
      children: [
        YfCard(
          child: Row(
            spacing: 16,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Image.asset('assets/icon/icon.png', width: 68, height: 68, semanticLabel: 'yfgo'),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    const YfWordmark('yfgo', size: 26),
                    Text(
                      w('Version {n}. Free, with no account and no adverts.', {'n': version}),
                      style: YfType.caption.copyWith(color: p.inkSoft),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        RowsCard([
          row(
            Ph.usersThree,
            w('Who made this map'),
            w('Millions of people, on OpenStreetMap'),
            () => context.push('/sources'),
          ),
          row(Ph.shieldCheck, w('Who yfgo talked to'), null, () => context.push('/net')),
          row(Ph.githubLogo, w('Code and new versions'), 'github.com/qa-p1/yfgo', () => out('$_home/releases')),
          row(Ph.warningCircle, w('Something is wrong'), w('Write it down on GitHub'), () => out('$_home/issues/new')),
          row(
            Ph.scroll,
            w('Licences of the parts'),
            null,
            () => showLicensePage(context: context, applicationName: 'yfgo', applicationVersion: version),
          ),
          row(Ph.copy, w('Copy the log'), w('The last lines yfgo wrote for itself, with no places in them'), () async {
            await Clipboard.setData(ClipboardData(text: Log.last.join('\n')));
            if (context.mounted) showYfToast(context, w('Copied.'));
          }),
        ]),
      ],
    );
  }
}
