import 'package:flutter/widgets.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';
import '../world/ways.dart';

IconData travelIcon(Travel t, {bool on = false}) => switch (t) {
  Travel.car => on ? PhFill.car : Ph.car,
  Travel.moto => on ? PhFill.motorcycle : Ph.motorcycle,
  Travel.metro => on ? PhFill.train : Ph.train,
  Travel.bike => on ? PhFill.bicycle : Ph.bicycle,
  Travel.walk => on ? PhFill.personSimpleWalk : Ph.personSimpleWalk,
};

String travelName(Travel t) => switch (t) {
  Travel.car => w('Car'),
  Travel.moto => w('Motorbike'),
  Travel.metro => w('Metro and bus'),
  Travel.bike => w('Cycle'),
  Travel.walk => w('Walk'),
};

/// What a way is called: by the wish it was found with, or by what it is best at.
String wayName(YfWayAbout a) => switch (a.why) {
  YfWayWhy.fastest => w('Fastest'),
  YfWayWhy.shortest || YfWayWhy.shorter => w('Shortest'),
  YfWayWhy.calmer => w('Calmest'),
  YfWayWhy.moreShade => w('Most shade'),
  YfWayWhy.moreLight => w('Best lit'),
  YfWayWhy.noSteps => w('No stairs'),
  YfWayWhy.new_ => w('New streets'),
  YfWayWhy.noToll => w('No toll'),
  YfWayWhy.lessClimb => w('Less climbing'),
  YfWayWhy.fewerTurns => w('Fewer turns'),
  YfWayWhy.slower => w('Another way'),
};

/// One true reason why somebody would take it. The numbers come from the core, which counted them.
String wayWhy(YfWayAbout a, Amounts m) => switch (a.why) {
  YfWayWhy.fastest => switch (travelOf(a.by)) {
    Travel.walk => w('The quickest on foot'),
    Travel.bike => w('The quickest by bicycle'),
    _ => w('The quickest without jams'),
  },
  YfWayWhy.shorter => w('{way} shorter than the fastest', {'way': m.way(a.amount)}),
  YfWayWhy.shortest => w('Nothing is shorter'),
  YfWayWhy.calmer => w('{n}% less of it on loud roads', {'n': a.amount.round()}),
  YfWayWhy.moreShade => w('{n}% more of it in the shade', {'n': a.amount.round()}),
  YfWayWhy.moreLight => w('{n}% more of it on lit streets', {'n': a.amount.round()}),
  YfWayWhy.noToll => w('Costs no toll'),
  YfWayWhy.lessClimb => w('{height} less to climb', {'height': m.height(a.amount)}),
  YfWayWhy.fewerTurns => wn(a.amount.round(), '{n} turn less', '{n} turns less'),
  YfWayWhy.noSteps => w('Not one step on the way'),
  YfWayWhy.new_ => w('{n}% of it on streets where you never were', {'n': a.amount.round()}),
  YfWayWhy.slower => w('{time} more than the fastest', {'time': m.time(a.amount < 60 ? 60 : a.amount)}),
};

/// About how much somebody burns on the way, in kilocalories, for 70 kg. An estimate, and called so.
double burnt(YfWayAbout a) => switch (travelOf(a.by)) {
  Travel.walk => a.metres / 1000 * 52 + a.climb * 0.55,
  Travel.bike => a.metres / 1000 * 24 + a.climb * 0.5,
  _ => 0,
};

/// How much traffic one breathes beside: 0 good, 1 some, 2 much. Inside a car it is not less.
int breath(YfWayAbout a) => a.loud < 0.22 ? 0 : (a.loud < 0.48 ? 1 : 2);
String breathWords(int b) => switch (b) {
  0 => w('Good air on this way'),
  1 => w('Some traffic beside you'),
  _ => w('Much traffic to breathe'),
};

/// The same in short, for a list of facts.
String breathShort(int b) => switch (b) {
  0 => w('good air'),
  1 => w('some traffic air'),
  _ => w('much traffic air'),
};
