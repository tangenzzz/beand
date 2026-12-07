// Finishing a bag: when only a few shots or brews are left in it, how to
// split the rest so nothing is left over (user 2026-12-07). Espresso shots
// may move a gram either way from the usual dose, a pour-over brew may take
// up to five grams more.
//
// Plan A keeps to what the bean is mostly brewed as (its usual profile or
// recipe); plan B, for an espresso bean, makes the last one a pour over.
// Past about three uses every rest can be split so (the spreads overlap),
// which is why the plans show up while five uses are left.

import 'dart:math' as math;

/// One past shot or brew, as far as the plans need it.
class BrewRecord {
  const BrewRecord({
    required this.time,
    required this.pourOver,
    this.machine,
    this.beanId,
    this.profile,
    this.dose,
    this.water,
  });

  final DateTime time;
  final int? beanId;
  final bool pourOver;

  /// Shots.machine: 'meticulous', 'gaggimate', 'espresso', 'pourover'.
  final String? machine;

  /// The profile or recipe name.
  final String? profile;
  final double? dose;

  /// Pour over: the water poured (Shots.finalWeight).
  final double? water;
}

/// What a bean is usually brewed as: the kind, the profile or recipe, the
/// median dose of the last five and, for pour over, the median ratio.
class UsualBrew {
  const UsualBrew({
    required this.pourOver,
    required this.dose,
    this.machine,
    this.profile,
    this.ratio,
  });

  final bool pourOver;

  /// Where it is brewed (Shots.machine), for the label.
  final String? machine;
  final double dose;
  final String? profile;

  /// Water ÷ dose (pour over only).
  final double? ratio;

  /// How far a dose may move: espresso ±1 g, pour over 0 to +5 g.
  double get minDose => pourOver ? dose : dose - 1;
  double get maxDose => pourOver ? dose + 5 : dose + 1;
}

enum PlanVariant { a, b }

/// A way to finish a bag: [shots] espresso shots of [shotDose] and
/// [brews] pour-over brews of [brewDose] each.
class BagPlan {
  const BagPlan({
    required this.variant,
    this.shots = 0,
    this.shotDose = 0,
    this.brews = 0,
    this.brewDose = 0,
    this.leftOver = 0,
  });

  final PlanVariant variant;
  final int shots;
  final double shotDose;
  final int brews;
  final double brewDose;

  /// Grams that stay in the bag (only when nothing fits exactly).
  final double leftOver;

  int get uses => shots + brews;
  bool get done => uses == 0;
}

const _uses = 5;
const _lastUses = 5;

double _median(List<double> v) {
  final s = [...v]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
}

/// The usual brew from [records] (newest last or in any order): the kind and
/// profile used most, its median dose over the last five. Null without
/// doses.
UsualBrew? usualBrew(Iterable<BrewRecord> records) {
  final withDose = [
    for (final r in records)
      if ((r.dose ?? 0) > 0) r,
  ]..sort((a, b) => a.time.compareTo(b.time));
  if (withDose.isEmpty) return null;
  final counts = <(bool, String?, String?), int>{};
  for (final r in withDose) {
    final key = (r.pourOver, r.machine, r.profile);
    counts[key] = (counts[key] ?? 0) + 1;
  }
  // Most used; on a tie the one used last.
  final last = withDose.last;
  var best = (last.pourOver, last.machine, last.profile);
  for (final e in counts.entries) {
    if (e.value > counts[best]!) best = e.key;
  }
  final group = withDose
      .where((r) => (r.pourOver, r.machine, r.profile) == best)
      .toList();
  final recent = group.sublist(math.max(0, group.length - _lastUses));
  final ratios = [
    for (final r in recent)
      if (r.pourOver && (r.water ?? 0) > 0) r.water! / r.dose!,
  ];
  return UsualBrew(
    pourOver: best.$1,
    machine: best.$2,
    profile: best.$3,
    dose: _median([for (final r in recent) r.dose!]),
    ratio: ratios.isEmpty ? null : _median(ratios),
  );
}

/// Whether [left] grams are few enough for plans: at most five usual uses.
bool nearlyEmpty(double left, UsualBrew main) =>
    left >= 0.5 && left <= main.dose * _uses + main.maxDose - main.dose;

/// Plans to finish [left] grams: A as [main], B (an espresso bean only)
/// with the last use a pour over like [pourOver]. A rest that can't be
/// split exactly gets one plan A with the least left over.
List<BagPlan> planBag(double left, UsualBrew main, {UsualBrew? pourOver}) {
  if (!nearlyEmpty(left, main)) return const [];
  final plans = <BagPlan>[];
  // A: always, exact or the closest (what the bean is brewed as).
  final a = _same(left, main) ?? _closest(left, main);
  if (a != null) plans.add(a);
  if (!main.pourOver && pourOver != null && pourOver.pourOver) {
    final b = _withBrew(left, main, pourOver);
    if (b != null) plans.add(b);
  }
  return plans;
}

BagPlan _plan(
  UsualBrew u,
  int n,
  double dose,
  PlanVariant v, [
  double off = 0,
]) => u.pourOver
    ? BagPlan(variant: v, brews: n, brewDose: dose, leftOver: off)
    : BagPlan(variant: v, shots: n, shotDose: dose, leftOver: off);

// All of the rest as the usual brew, the dose closest to the usual one.
BagPlan? _same(double left, UsualBrew u) {
  BagPlan? best;
  double? bestDiff;
  for (var n = 1; n <= _uses + 1; n++) {
    final dose = left / n;
    if (dose < u.minDose - 1e-9 || dose > u.maxDose + 1e-9) continue;
    final diff = (dose - u.dose).abs();
    if (bestDiff == null || diff < bestDiff) {
      best = _plan(u, n, dose, PlanVariant.a);
      bestDiff = diff;
    }
  }
  return best;
}

// Shots as usual (±1 g), the last one a pour over of up to +5 g; as many
// shots as fit.
BagPlan? _withBrew(double left, UsualBrew shot, UsualBrew brew) {
  for (var k = _uses; k >= 0; k--) {
    final split = splitRest(left, k, 1, shot, brew);
    if (split != null) {
      return BagPlan(
        variant: PlanVariant.b,
        shots: k,
        shotDose: split.$1,
        brews: 1,
        brewDose: split.$2,
      );
    }
  }
  return null;
}

/// [left] split into [shots] shots and [brews] brews within their spreads,
/// shots as close to usual as the brews allow: (shot dose, brew dose), or
/// null if it can't be done.
(double, double)? splitRest(
  double left,
  int shots,
  int brews,
  UsualBrew shot,
  UsualBrew brew,
) {
  if (shots == 0 && brews == 0) return null;
  if (shots == 0) {
    final b = left / brews;
    return b >= brew.minDose - 1e-9 && b <= brew.maxDose + 1e-9 ? (0, b) : null;
  }
  if (brews == 0) {
    final s = left / shots;
    return s >= shot.minDose - 1e-9 && s <= shot.maxDose + 1e-9 ? (s, 0) : null;
  }
  // Brews take what usual shots leave, within their spread; the shots the
  // rest.
  final b = ((left - shots * shot.dose) / brews).clamp(
    brew.minDose,
    brew.maxDose,
  );
  final s = (left - brews * b) / shots;
  if (s < shot.minDose - 1e-9 || s > shot.maxDose + 1e-9) return null;
  return (s, b);
}

// Nothing fits: as many uses at the highest dose as the rest allows, the
// remainder stays. Null when not even one use is left.
BagPlan? _closest(double left, UsualBrew u) {
  final n = (left / u.maxDose).floor();
  if (n == 0) return null;
  final dose = math.min(u.maxDose, left / n);
  return _plan(u, n, dose, PlanVariant.a, left - n * dose);
}

/// An active plan with what is left of it: the counts minus the uses since
/// it was chosen, the doses worked out anew from the grams left.
BagPlan? replan(
  BagPlan chosen, {
  required double left,
  required int shotsSince,
  required int brewsSince,
  required UsualBrew shot,
  UsualBrew? brew,
}) {
  final shots = math.max(0, chosen.shots - shotsSince);
  final brews = math.max(0, chosen.brews - brewsSince);
  if (left < 0.5 || shots + brews == 0) return null;
  final b = brew ?? shot;
  final split = splitRest(left, shots, brews, shot, b);
  // Off the spreads (a plan with a rest, a dose changed by hand): share it
  // out evenly, but never above the top of the spread — what is more stays
  // in the bag.
  final (s, d) =
      split ??
      (
        shots == 0
            ? 0.0
            : math.min(shot.maxDose, (left - brews * b.dose) / shots),
        brews == 0
            ? 0.0
            : shots == 0
            ? math.min(b.maxDose, left / brews)
            : b.dose,
      );
  return BagPlan(
    variant: chosen.variant,
    shots: shots,
    shotDose: s,
    brews: brews,
    brewDose: d,
    leftOver: math.max(0, left - shots * s - brews * d),
  );
}

/// "Meticulous", "GaggiMate", "Espresso" or "Pour over".
String brewPlaceLabel(UsualBrew u) => switch (u.machine) {
  _ when u.pourOver => 'Pour over',
  'meticulous' => 'Meticulous',
  'gaggimate' => 'GaggiMate',
  _ => 'Espresso',
};
