import 'package:flutter/widgets.dart' show IconData;
import 'package:yf_kit/yf_kit.dart' show Ph;

import '../core/words/amounts.dart';
import '../core/words/words.dart';
import 'weather.dart';

/// Something to take along, and why when that is not plain.
class Pack {
  const Pack(this.key, this.icon, this.title, {this.why = ''});

  /// Stays the same, so that a tick stays when the list is made again.
  final String key;
  final IconData icon;
  final String title, why;
}

/// The list for a trip: from its days, the weather, the places in the plan and the plugs there.
List<(String, List<Pack>)> packFor({
  required int days,
  TripWeather? weather,
  Set<String> kinds = const {},
  List<String> plugs = const [],
  List<String> homePlugs = const [],
  bool abroad = false,
  bool flies = false,
  Amounts amounts = const Amounts(),
}) {
  final n = days.clamp(1, 7), low = weather?.low, high = weather?.high, wet = weather?.wetDays ?? 0;
  bool any(Iterable<String> k) => k.any(kinds.contains);
  final other = plugs.where((x) => !homePlugs.contains(x)).toList();
  // A flat plug with two pins (C) goes into most of the round ones.
  final fits = plugs.isEmpty || homePlugs.isEmpty || plugs.any(homePlugs.contains);
  return [
    (
      w('Never without'),
      [
        Pack('papers', Ph.identificationCard, abroad ? w('Passport') : w('Your papers')),
        Pack('tickets', Ph.ticket, w('Tickets and bookings'), why: w('They are in this trip too, offline')),
        Pack('cards', Ph.creditCard, w('Cards and some cash')),
        Pack('phone', Ph.plugCharging, w('Phone and charger')),
        Pack('medicine', Ph.pill, w('Your medicine')),
        if (abroad && !fits)
          Pack(
            'adapter',
            Ph.plug,
            w('An adapter for the plugs'),
            why: w('Plugs {letters} there', {'letters': other.join(', ')}),
          ),
      ],
    ),
    (
      w('Clothes'),
      [
        Pack('shirts', Ph.tShirt, wn(n, '{n} shirt', '{n} shirts'), why: days > 7 ? w('For a week, then wash') : ''),
        Pack('under', Ph.sock, w('Underwear and socks for {n} days', {'n': n})),
        Pack('trousers', Ph.pants, wn(1 + n ~/ 4, '{n} pair of trousers', '{n} pairs of trousers')),
        Pack('shoes', Ph.sneaker, w('Shoes that are good for a long day')),
        Pack('sleep', Ph.moon, w('Something to sleep in')),
        if (low != null && low < 12)
          Pack('jacket', Ph.coatHanger, w('A warm jacket'), why: w('{t} at night', {'t': amounts.heat(low)})),
        if (low != null && low < 4) Pack('gloves', Ph.snowflake, w('Gloves, hat and scarf')),
        if (low != null && low >= 12 && low < 18) Pack('sweater', Ph.hoodie, w('A sweater for the evening')),
        if (high != null && high > 26)
          Pack('shorts', Ph.sun, w('Light clothes'), why: w('Up to {t}', {'t': amounts.heat(high)})),
        if (any(const ['temple', 'mosque', 'church', 'gurdwara', 'synagogue', 'worship']))
          Pack(
            'cover',
            Ph.hoodie,
            w('Something that covers shoulders and knees'),
            why: w('For the temples and churches in your plan'),
          ),
        if (any(const ['beach', 'swimming_pool', 'lake', 'waterfall', 'island']))
          Pack('swim', Ph.swimmingPool, w('Swimwear and a towel')),
        if (any(const ['peak', 'trail', 'nature_reserve', 'cave', 'forest', 'hut']))
          Pack('boots', Ph.boot, w('Walking boots'), why: w('For the hills in your plan')),
        if (any(const ['theatre'])) Pack('nice', Ph.dress, w('Something nice for the evening')),
      ],
    ),
    (
      w('Bag for the day'),
      [
        Pack('water', Ph.drop, w('A bottle for water')),
        if (wet > 0)
          Pack('umbrella', Ph.umbrella, w('An umbrella'), why: wn(wet, 'Rain on {n} day', 'Rain on {n} days')),
        if ((high != null && high > 24) || any(const ['beach', 'peak']))
          Pack('sun', Ph.sunglasses, w('Sun cream, hat and sunglasses')),
        Pack('power', Ph.batteryCharging, w('A power bank'), why: w('Maps with the screen on need it')),
        if (any(const ['peak', 'trail', 'nature_reserve', 'cave']))
          Pack('aid', Ph.firstAidKit, w('Plasters and a small light')),
        if (any(const ['camp_site'])) Pack('tent', Ph.tent, w('Tent, sleeping bag and a cooker')),
      ],
    ),
    (
      w('Washing'),
      [
        Pack('teeth', Ph.tooth, w('Toothbrush and paste')),
        Pack(
          'soap',
          Ph.handSoap,
          w('Soap and what you use every day'),
          why: flies ? w('In the plane at most 100 ml each') : '',
        ),
      ],
    ),
  ];
}
