import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/learn.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/tell.dart';
import '../core/words/words.dart';
import 'trip.dart';

/// So many minutes for shoes, keys and the lift.
const shoesSetting = Setting('way.shoes', 10);

/// The reminder that is set: the moment to leave and the place, so that the delay can be learnt.
const reminderSetting = Setting<Map<String, Object?>>('way.reminder', {});

/// Leave now, leave at, or be there by. Tells when to go, and reminds the person with time to put shoes on.
class WhenPage extends ConsumerStatefulWidget {
  const WhenPage({super.key, required this.trip});
  final TripKey trip;
  @override
  ConsumerState<WhenPage> createState() => _WhenPageState();
}

class _WhenPageState extends ConsumerState<WhenPage> {
  late WhenGo _when = ref.read(tripProvider(widget.trip)).when;

  /// The next full quarter of an hour, a while ahead.
  static int _soon() => ((Clock.unix + 45 * 60) ~/ 900) * 900;

  void _set(WhenGo x) {
    setState(() => _when = x);
    ref.read(tripProvider(widget.trip).notifier).when(x);
  }

  Future<void> _time() async {
    final t = moment(_when.at), m = ref.read(amountsProvider);
    final got = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(t),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: !m.halfDay),
        child: child!,
      ),
    );
    if (got == null || !mounted) return;
    var at = DateTime(t.year, t.month, t.day, got.hour, got.minute);
    // A time that is gone today is meant for tomorrow.
    final now = Clock.now();
    if (at.isBefore(now) && t.day == now.day && t.month == now.month)
      at = DateTime(t.year, t.month, t.day + 1, got.hour, got.minute);
    _set(WhenGo(_when.kind, at.millisecondsSinceEpoch ~/ 1000));
  }

  void _day(int ahead) {
    final t = moment(_when.at), d = Clock.now();
    _set(WhenGo(_when.kind, DateTime(d.year, d.month, d.day + ahead, t.hour, t.minute).millisecondsSinceEpoch ~/ 1000));
  }

  static const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

  Future<void> _remind(int door, String to) async {
    // Kept also when somebody leaves the page while the system asks.
    final box = ProviderScope.containerOf(context, listen: false);
    if (!await Tell.ask()) {
      if (mounted) showYfToast(context, w('The settings of this device keep notices from yfgo.'));
      return;
    }
    final shoes = box.read(settingsProvider.notifier).get(shoesSetting), m = box.read(amountsProvider);
    await Tell.at(
      TellId.leave,
      door - shoes * 60,
      w('Leave in {n} min', {'n': shoes}),
      w('To {place}, at {time}', {'place': to, 'time': m.hour(door)}),
      route: '/',
    );
    box.read(settingsProvider.notifier).put(reminderSetting, {'at': door, 'to': to});
    if (mounted) showYfToast(context, w('I tell you at {time}.', {'time': m.hour(door - shoes * 60)}));
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(tripProvider(widget.trip)), p = context.yf, m = ref.watch(amountsProvider);
    final trip = ref.read(tripProvider(widget.trip).notifier);
    final seconds = v.seconds, late = ref.watch(setting(lateSetting)), shoes = ref.watch(setting(shoesSetting));
    final reminder = ref.watch(setting(reminderSetting));
    final today = Clock.now(), day = moment(_when.at);
    final ahead = _when.kind == WhenKind.now
        ? 0
        : DateTime(day.year, day.month, day.day).difference(DateTime(today.year, today.month, today.day)).inHours ~/ 23;
    final door = seconds == null ? null : trip.door(seconds);
    final ahead2 = door != null && door - shoes * 60 > Clock.unix;
    return MapPage(
      head: PageTop(w('When?')),
      children: [
        YfCard(
          child: YfSegmented<WhenKind>(
            values: WhenKind.values,
            labels: [w('Now'), w('Leave at'), w('Be there by')],
            value: _when.kind,
            onChanged: (k) => _set(k == WhenKind.now ? const WhenGo() : WhenGo(k, _when.at > 0 ? _when.at : _soon())),
          ),
        ),
        if (_when.kind != WhenKind.now) ...[
          YfPress(
            onTap: _time,
            radius: YfRadii.card,
            color: p.surface,
            label: w('Change the time, {time}', {'time': m.hour(_when.at)}),
            child: ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: FittedBox(
                    child: Text(m.hour(_when.at), style: YfType.display.copyWith(color: p.ink)),
                  ),
                ),
              ),
            ),
          ),
          YfChips<int>(
            scroll: true,
            value: ahead,
            choices: [
              YfChoice(0, w('Today')),
              YfChoice(1, w('Tomorrow')),
              for (var i = 2; i < 7; i++)
                YfChoice(i, w(_days[(DateTime(today.year, today.month, today.day + i).weekday - 1) % 7])),
            ],
            onChanged: _day,
          ),
        ],
        if (seconds != null && door != null)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Text(
                  _when.kind == WhenKind.arrive
                      ? w('Leave at {time}', {'time': m.hour(door)})
                      : w('There at {time}', {'time': m.hour(trip.leaving(seconds) + seconds.round())}),
                  style: YfType.heading.copyWith(color: p.ink),
                ),
                Text(
                  late >= 1 && _when.kind == WhenKind.arrive
                      ? w('You are usually {n} min late out of the door. That is counted in.', {'n': late.round()})
                      : w('{time} on the way', {'time': m.time(seconds)}),
                  style: YfType.caption.copyWith(color: p.inkSoft),
                ),
                if (_when.kind != WhenKind.now && ahead2)
                  YfQuietButton(
                    label: reminder['at'] == door ? w('Do not remind me') : w('Remind me {n} min before', {'n': shoes}),
                    icon: reminder['at'] == door ? Ph.bellSlash : Ph.bell,
                    onTap: () {
                      if (reminder['at'] == door) {
                        Tell.cancel(TellId.leave);
                        ref.read(settingsProvider.notifier).forget(reminderSetting);
                      } else {
                        _remind(door, v.to.title);
                      }
                    },
                  ),
              ],
            ),
          ),
        if (_when.kind != WhenKind.now)
          YfCard(
            child: YfSliderRow(
              label: w('Time for shoes'),
              value: shoes.toDouble(),
              min: 0,
              max: 45,
              unit: ' ${w('min')}',
              onChanged: (x) => ref.read(settingsProvider.notifier).put(shoesSetting, x.round()),
            ),
          ),
      ],
    );
  }
}

/// The person sets off: how late against the reminder is learnt, slowly, and only up to half an hour.
void setOff(Settings s, int now) {
  final r = s.get(reminderSetting), at = r['at'];
  if (at is! int) return;
  final late = (now - at) / 60;
  if (late > -20 && late < 45 && s.get(learnSetting)) {
    final old = s.get(lateSetting);
    s.put(lateSetting, (old + (late.clamp(0, 30) - old) * 0.3).clamp(0, 30).toDouble());
  }
  s.forget(reminderSetting);
  Tell.cancel(TellId.leave);
}
