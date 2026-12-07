import 'package:flutter/material.dart';

import '../../services/bag_plan_service.dart';
import '../../theme/app_theme.dart';

/// The chosen plan to finish the bag (Beans tab) for [beanId]: the next
/// dose (to 0.1 g, as the ruler) and how many are left of this kind; null
/// without one. Worked out anew after every shot or brew.
({double dose, int count})? planNext(
  BuildContext context,
  int? beanId, {
  required bool pourOver,
}) {
  final id = beanId;
  if (id == null) return null;
  final plan = BagPlanService.maybeOf(context)?.activeFor(id);
  if (plan == null) return null;
  final count = pourOver ? plan.brews : plan.shots;
  if (count == 0) return null;
  final dose = pourOver ? plan.brewDose : plan.shotDose;
  return (dose: (dose * 10).round() / 10, count: count);
}

/// Next to the dose in the Pre-Shot and Pre-Brew cards, which the plan has
/// set: how many are left — "× 3", highlighted, as large as the dose.
class PlanDoseHint extends StatelessWidget {
  const PlanDoseHint({super.key, required this.count});

  final int count;

  /// The hint, or null without a plan (for valueSuffix).
  static Widget? of(
    BuildContext context,
    int? beanId, {
    required bool pourOver,
  }) {
    final next = planNext(context, beanId, pourOver: pourOver);
    return next == null ? null : PlanDoseHint(count: next.count);
  }

  @override
  Widget build(BuildContext context) => Padding(
    // A little more room to the dose than valueSuffix's 5 px.
    padding: const EdgeInsets.only(left: 5),
    child: Text(
      '× $count',
      key: const ValueKey('plan-dose-hint'),
      style: TextStyle(color: context.colors.accent, fontSize: 15),
    ),
  );
}
