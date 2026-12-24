import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/tell.dart';
import '../core/words/words.dart';
import '../core/yours.dart';

/// Keep the place by itself when the car is left.
const noticeParked = Setting('parked.notice', true);

const _kept = Setting<Map<String, Object?>>('parked', {});

/// Where the car stands.
class ParkedCar {
  const ParkedCar({
    required this.at,
    required this.when,
    this.floor = '',
    this.note = '',
    this.photo = '',
    this.until = 0,
    this.byItself = false,
  });
  factory ParkedCar.fromJson(Map<String, Object?> j) => ParkedCar(
    at: ((j['lon']! as num).toDouble(), (j['lat']! as num).toDouble()),
    when: (j['when']! as num).toInt(),
    floor: j['floor'] as String? ?? '',
    note: j['note'] as String? ?? '',
    photo: j['photo'] as String? ?? '',
    until: (j['until'] as num?)?.toInt() ?? 0,
    byItself: j['byItself'] == true,
  );
  final Point at;
  final int when;
  final String floor, note;

  /// The name of a file in the folder `photos`.
  final String photo;

  /// When the meter runs out, Unix seconds, 0 without one.
  final int until;
  final bool byItself;

  Map<String, Object?> toJson() => {
    'lon': at.$1,
    'lat': at.$2,
    'when': when,
    'floor': floor,
    'note': note,
    'photo': photo,
    'until': until,
    'byItself': byItself,
  };

  ParkedCar copy({String? floor, String? note, String? photo, int? until}) => ParkedCar(
    at: at,
    when: when,
    floor: floor ?? this.floor,
    note: note ?? this.note,
    photo: photo ?? this.photo,
    until: until ?? this.until,
  );

  Spot get spot => Spot(at: at, name: w('Where I parked'), kind: 'parking', source: 'you', note: floor);
}

final parkedProvider = NotifierProvider<Parked, ParkedCar?>(Parked.new);

class Parked extends Notifier<ParkedCar?> {
  @override
  ParkedCar? build() {
    final j = ref.watch(setting(_kept));
    return j.isEmpty ? null : ParkedCar.fromJson(j);
  }

  void here(Point at, {bool byItself = false, int? when}) {
    Tell.cancel(TellId.meter);
    _put(ParkedCar(at: at, when: when ?? Clock.unix, byItself: byItself));
    ref.read(yourPlaces).role(Spot(at: at, name: w('Where I parked'), kind: 'parking', source: 'you'), 'car');
  }

  void change(ParkedCar c) => _put(c);

  void _put(ParkedCar c) => ref.read(settingsProvider.notifier).put(_kept, c.toJson());

  /// The meter: a notice ten minutes before it runs out, or at half of a short time.
  Future<void> meter(int minutes) async {
    final c = state;
    if (c == null) return;
    await Tell.cancel(TellId.meter);
    if (minutes == 0) return _put(c.copy(until: 0));
    final until = Clock.unix + minutes * 60, before = minutes > 20 ? 10 : (minutes / 2).ceil();
    _put(c.copy(until: until));
    await Tell.ask();
    await Tell.at(
      TellId.meter,
      until - before * 60,
      w('The meter runs out in {n} min', {'n': before}),
      w('Your car waits where you parked.'),
      route: '/parked',
      loud: true,
    );
  }

  Future<void> forget() async {
    final c = state;
    await Tell.cancel(TellId.meter);
    ref.read(settingsProvider.notifier).forget(_kept);
    if (c != null) {
      await ref.read(yourPlaces).set(Spot(at: c.at, name: w('Where I parked'), kind: 'parking', source: 'you'), {
        'role': null,
      });
    }
  }
}
