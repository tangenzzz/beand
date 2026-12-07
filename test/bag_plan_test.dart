import 'package:beand/models/bag_plan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const espresso = UsualBrew(pourOver: false, dose: 18, profile: 'Slow Bloom');
  const v60 = UsualBrew(pourOver: true, dose: 15, profile: 'V60', ratio: 16);

  test('A spreads the rest over the usual shots, B ends with a brew', () {
    final plans = planBag(56, espresso, pourOver: v60);
    expect(plans, hasLength(2));
    final a = plans.first;
    expect((a.variant, a.shots, a.brews), (PlanVariant.a, 3, 0));
    expect(a.shotDose, closeTo(18.67, 0.01));
    final b = plans.last;
    expect((b.variant, b.shots, b.brews), (PlanVariant.b, 2, 1));
    expect(b.shotDose, 18);
    expect(b.brewDose, 20);
  });

  test('a pour-over bean: brews of up to five grams more', () {
    final plans = planBag(47, v60);
    expect(plans.single.brews, 3);
    expect(plans.single.brewDose, closeTo(15.67, 0.01));
  });

  test('not yet: more than five uses left', () {
    expect(planBag(120, espresso), isEmpty);
    expect(planBag(91, espresso), isNotEmpty);
  });

  test('58 g: A is the closest (1 g stays), B fits exactly', () {
    final plans = planBag(58, espresso, pourOver: v60);
    expect((plans[0].shots, plans[0].shotDose, plans[0].leftOver), (3, 19, 1));
    expect((plans[1].shots, plans[1].shotDose, plans[1].brewDose), (2, 19, 20));
  });

  test('a gap: the closest plan says what stays', () {
    final plans = planBag(25, espresso);
    expect(plans.single.shots, 1);
    expect(plans.single.shotDose, 19);
    expect(plans.single.leftOver, closeTo(6, 0.001));
    // 7 g after a shot is too little for a brew, 25 g too much for one.
    expect(planBag(25, espresso, pourOver: v60).single.leftOver, 6);
    expect(planBag(10, espresso), isEmpty);
  });

  test('the usual brew: most used profile, median of its last five doses', () {
    final t = DateTime(2026);
    BrewRecord r(
      int i,
      double dose, {
      String p = 'Slow Bloom',
      bool po = false,
    }) => BrewRecord(
      time: t.add(Duration(days: i)),
      pourOver: po,
      profile: p,
      dose: dose,
      water: po ? dose * 16 : null,
    );
    final usual = usualBrew([
      for (var i = 0; i < 7; i++) r(i, i < 2 ? 30 : 18),
      r(8, 15, p: 'V60', po: true),
    ])!;
    expect(
      (usual.pourOver, usual.profile, usual.dose),
      (false, 'Slow Bloom', 18),
    );
    final po = usualBrew([
      r(1, 15, p: 'V60', po: true),
      r(2, 16, p: 'V60', po: true),
    ])!;
    expect(po.ratio, 16);
  });

  test('an active plan counts down and works the doses out anew', () {
    final chosen = planBag(58, espresso, pourOver: v60).last; // 2 × 19 + 20
    // One shot of 19 g made: 39 g left, one shot and the brew to go.
    final now = replan(
      chosen,
      left: 39,
      shotsSince: 1,
      brewsSince: 0,
      shot: espresso,
      brew: v60,
    )!;
    expect((now.shots, now.brews), (1, 1));
    expect(now.shotDose + now.brewDose, closeTo(39, 0.001));
    expect(now.brewDose, 20);
    expect(now.shotDose, 19);
    expect(
      replan(
        chosen,
        left: 0,
        shotsSince: 2,
        brewsSince: 1,
        shot: espresso,
        brew: v60,
      ),
      isNull,
    );
  });
}
