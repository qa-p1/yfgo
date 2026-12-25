import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/clock.dart';
import '../core/countries.dart';
import '../core/leave.dart';
import '../core/rates.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/ui/number_row.dart';
import '../core/words/money.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';
import 'money.dart';
import 'trip.dart';

String personName(String x) => x == me ? w('You') : x;

/// The money of the place, if the trip has no other.
String _moneyOf(WidgetRef ref, Trip t) {
  if (t.money.isNotEmpty) return t.money;
  final code = yfZone(lon: t.where.at.$1, lat: t.where.at.$2, when: Clock.unix).country;
  return ref.watch(countriesProvider).value?[code]?.money.firstOrNull ?? Money.of(code).code;
}

/// Who paid what, and how everybody becomes even again.
class MoneyPage extends ConsumerWidget {
  const MoneyPage({super.key, required this.trip});
  final String trip;

  Future<void> _people(BuildContext context, Trip t) =>
      showYfSheet<void>(context, builder: (context) => _People(trip: t.id));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tripProvider(trip)), p = context.yf, m = ref.watch(amountsProvider);
    if (t == null) return MapPage(head: PageTop(w('Money')), children: const []);
    final pays = ref.watch(tripPays(t.id)), code = _moneyOf(ref, t), people = [me, ...t.people];
    final other = pays.any((x) => x.code != code);
    final rates = other ? ref.watch(ratesProvider).value ?? Rates.none : Rates.none;
    final s = settleUp(pays, people, code, rates), show = Money(code);
    return MapPage(
      head: PageTop(
        w('Money'),
        actions: [
          YfIconButton(icon: Ph.usersThree, label: w('Who comes along'), onTap: () => _people(context, t)),
          YfIconButton(icon: Ph.coins, label: w('Change the money'), onTap: () => _currency(context, ref, t, code)),
        ],
      ),
      bottom: YfPrimaryButton(
        label: w('Somebody paid'),
        icon: Ph.plus,
        onTap: () => context.push('/trips/pay', extra: (t.id, '')),
      ),
      children: [
        if (pays.isEmpty)
          CalmCard(
            w('Nothing was paid yet.'),
            icon: Ph.wallet,
            detail: w('Write down who paid for what, in any currency. yfgo says who owes whom.'),
            action: t.people.isEmpty ? w('Who comes along?') : null,
            onAction: () => _people(context, t),
          )
        else ...[
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(show.say(s.sum, m), style: YfType.headline.copyWith(color: p.ink)),
                Text(
                  people.length < 2
                      ? w('All together')
                      : w('All together, {sum} each', {'sum': show.say(s.sum / people.length, m)}),
                  style: YfType.caption.copyWith(color: p.inkSoft),
                ),
              ],
            ),
          ),
          if (people.length > 1)
            s.owes.isEmpty
                ? CalmCard(w('Everybody is even.'), icon: Ph.checkCircle)
                : RowsCard([
                    for (final o in s.owes)
                      PlainRow(
                        lead: const YfBadge(Ph.arrowRight),
                        title: PlainRow.titleText(
                          context,
                          o.from == me
                              ? w('You owe {name} {sum}', {'name': personName(o.to), 'sum': show.say(o.amount, m)})
                              : o.to == me
                              ? w('{name} owes you {sum}', {'name': o.from, 'sum': show.say(o.amount, m)})
                              : w('{a} owes {b} {sum}', {'a': o.from, 'b': o.to, 'sum': show.say(o.amount, m)}),
                        ),
                        under: PlainRow.underText(context, w('Tap when it is given back')),
                        onTap: () => ref
                            .read(trips)
                            .thing(
                              t.id,
                              'pay',
                              Pay(
                                id: '',
                                amount: o.amount,
                                code: code,
                                what: w('Given back'),
                                who: o.from,
                                others: [o.to],
                                when: Clock.unix,
                              ).toJson(),
                            ),
                      ),
                  ]),
          for (final e in s.left.entries)
            CalmCard(
              w('{sum} is not counted', {'sum': Money(e.key).say(e.value, m)}),
              icon: Ph.info,
              detail: w('No rate is known for {code} now. It counts as soon as there is one.', {'code': e.key}),
            ),
          if (other && rates.day.isNotEmpty)
            Text(
              w('Rates of the European Central Bank, {day}.', {'day': rates.day}),
              style: YfType.caption.copyWith(color: p.inkSoft),
            ),
          RowsCard([
            for (final x in pays)
              PlainRow(
                lead: const YfBadge(Ph.receipt),
                title: PlainRow.titleText(context, x.what.isEmpty ? w('Something') : x.what),
                under: PlainRow.underText(
                  context,
                  [
                    w('{name} paid', {'name': personName(x.who)}),
                    if (x.others.isNotEmpty) w('for {names}', {'names': x.others.map(personName).join(', ')}),
                    if (x.when > 0) m.day(x.when),
                  ].join(', '),
                ),
                trailing: Text(Money(x.code).say(x.amount, m), style: YfType.number.copyWith(color: p.ink)),
                onTap: () => context.push('/trips/pay', extra: (t.id, x.id)),
              ),
          ]),
        ],
      ],
    );
  }

  Future<void> _currency(BuildContext context, WidgetRef ref, Trip t, String now) async {
    final all = ref.read(trips), x = await pickMoney(context, ref, now);
    if (x != null) await all.set(t.id, {'money': x});
  }
}

/// Lets the person choose a currency: those near at hand first, then all that there is a rate for.
Future<String?> pickMoney(BuildContext context, WidgetRef ref, String now) => showYfSheet<String>(
  context,
  builder: (context) => Consumer(
    builder: (context, ref, _) {
      final rates = ref.watch(ratesProvider).value ?? Rates.none;
      final all = {
        now,
        Money.of(ref.watch(setting(countrySetting))).code,
        'EUR',
        'USD',
        ...(rates.euro.keys.toList()..sort()),
        ...(ref.watch(countriesProvider).value ?? const {}).values.expand((c) => c.money).toList()..sort(),
      }.where((c) => c.length == 3);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          Text(w('Which money?'), style: YfType.heading.copyWith(color: context.yf.ink)),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final c in all)
                YfPress(
                  onTap: () => leave(context, c),
                  selected: c == now,
                  radius: YfRadii.chip,
                  color: c == now ? context.yf.accent : context.yf.raised,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    child: Text(
                      c,
                      style: YfType.strong.copyWith(color: c == now ? context.yf.onAccent : context.yf.ink),
                    ),
                  ),
                ),
            ],
          ),
        ],
      );
    },
  ),
);

class _People extends ConsumerStatefulWidget {
  const _People({required this.trip});
  final String trip;
  @override
  ConsumerState<_People> createState() => _PeopleState();
}

class _PeopleState extends ConsumerState<_People> {
  final _name = TextEditingController();
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _add() {
    final n = _name.text.trim(), t = ref.read(tripProvider(widget.trip));
    if (n.isEmpty || t == null || n == me || t.people.contains(n)) return;
    _name.clear();
    ref.read(trips).set(t.id, {
      'people': [...t.people, n],
    }).ignore();
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tripProvider(widget.trip)), pays = ref.watch(tripPays(widget.trip));
    if (t == null) return const SizedBox.shrink();
    bool used(String n) => pays.any((x) => x.who == n || x.others.contains(n));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [
        Text(w('Who comes along?'), style: YfType.heading.copyWith(color: context.yf.ink)),
        for (final n in t.people)
          PlainRow(
            lead: const YfBadge(Ph.user),
            title: PlainRow.titleText(context, n),
            under: used(n) ? PlainRow.underText(context, w('Has a part in what was paid')) : null,
            trailing: used(n)
                ? const SizedBox.shrink()
                : YfIconButton(
                    icon: Ph.x,
                    label: w('Remove {name}', {'name': n}),
                    onTap: () => ref.read(trips).set(t.id, {
                      'people': [
                        for (final x in t.people)
                          if (x != n) x,
                      ],
                    }).ignore(),
                  ),
          ),
        YfField(
          controller: _name,
          hint: w('A name'),
          icon: Ph.userPlus,
          onSubmitted: (_) => _add(),
          trailing: YfIconButton(icon: Ph.plus, label: w('Add'), onTap: _add),
        ),
        YfPrimaryButton(
          label: w('Done'),
          onTap: () {
            _add();
            leave(context);
          },
        ),
      ],
    );
  }
}

/// One payment.
class PayPage extends ConsumerStatefulWidget {
  const PayPage({super.key, required this.trip, this.id = ''});
  final String trip, id;
  @override
  ConsumerState<PayPage> createState() => _PayPageState();
}

class _PayPageState extends ConsumerState<PayPage> with Once {
  late final Pay? _old = ref.read(tripPays(widget.trip)).where((p) => p.id == widget.id).firstOrNull;
  late final _amount = TextEditingController(text: _old == null ? '' : writeNumber(_old.amount));
  late final _what = TextEditingController(text: _old?.what ?? '');
  late String? _code = _old?.code;
  late String _who = _old?.who ?? me;
  late Set<String> _for = {...?_old?.others};

  @override
  void initState() {
    super.initState();
    // Made now and not when they are first drawn: a page that closes before could not make them any more.
    [_amount, _what];
  }

  @override
  void dispose() {
    _amount.dispose();
    _what.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tripProvider(widget.trip)), p = context.yf;
    if (t == null) return MapPage(head: PageTop(w('Money')), children: const []);
    final people = [me, ...t.people], code = _code ?? _moneyOf(ref, t);
    // Nobody chosen is all of them.
    final whom = _for.isEmpty ? people.toSet() : _for;
    final amount = readNumber(_amount.text);
    Widget chips(Set<String> on, void Function(String) then) => Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final x in people)
          YfPress(
            onTap: () => setState(() => then(x)),
            selected: on.contains(x),
            radius: YfRadii.chip,
            color: on.contains(x) ? p.accent : p.raised,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text(personName(x), style: YfType.strong.copyWith(color: on.contains(x) ? p.onAccent : p.ink)),
            ),
          ),
      ],
    );
    return MapPage(
      head: PageTop(
        _old == null ? w('Somebody paid') : w('Change this payment'),
        actions: [
          if (_old != null)
            YfIconButton(
              icon: Ph.trash,
              label: w('Remove this payment'),
              onTap: () {
                ref.read(trips).removeThing(widget.id).ignore();
                leave(context);
              },
            ),
        ],
      ),
      bottom: YfPrimaryButton(
        label: w('Keep it'),
        icon: Ph.check,
        onTap: amount == null || amount == 0
            ? null
            : () => once(() async {
                final out = leaver(context);
                await ref
                    .read(trips)
                    .thing(
                      t.id,
                      'pay',
                      Pay(
                        id: '',
                        amount: amount,
                        code: code,
                        what: _what.text.trim(),
                        who: _who,
                        others: whom.length == people.length ? const [] : whom.toList(),
                        when: _old?.when ?? Clock.unix,
                      ).toJson(),
                      id: widget.id.isEmpty ? null : widget.id,
                    );
                out();
              }),
      ),
      children: [
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: YfField(
                      controller: _amount,
                      hint: w('How much?'),
                      keyboard: const TextInputType.numberWithOptions(decimal: true),
                      autofocus: _old == null,
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  YfQuietButton(
                    label: code,
                    expand: false,
                    onTap: () async {
                      final x = await pickMoney(context, ref, code);
                      if (x != null && mounted) setState(() => _code = x);
                    },
                  ),
                ],
              ),
              YfField(controller: _what, hint: w('For what? Dinner, taxi, tickets')),
            ],
          ),
        ),
        if (people.length > 1) ...[
          YfSection(w('Who paid?')),
          YfCard(child: chips({_who}, (x) => _who = x)),
          YfSection(w('For whom?')),
          YfCard(
            child: chips(whom, (x) {
              final next = {...whom};
              next.contains(x) ? next.remove(x) : next.add(x);
              if (next.isNotEmpty) _for = next;
            }),
          ),
        ],
      ],
    );
  }
}
