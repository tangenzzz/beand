import 'package:flutter/material.dart';

import '../../services/bag_plan_service.dart';
import '../../theme/app_theme.dart';

/// Next to the dose in the Pre-Shot and Pre-Brew cards: the chosen plan to
/// finish the bag (Beans tab), its dose and how many are left — "19 g ×2".
/// Worked out anew after every shot or brew; nothing without a plan for
/// this kind.
class PlanDoseHint extends StatelessWidget {
  const PlanDoseHint({super.key, required this.beanId, required this.pourOver});

  final int? beanId;
  final bool pourOver;

  /// The hint, or null when there is nothing to show (for valueSuffix).
  static Widget? of(
    BuildContext context,
    int? beanId, {
    required bool pourOver,
  }) {
    final id = beanId;
    if (id == null) return null;
    final plan = BagPlanService.maybeOf(context)?.activeFor(id);
    if (plan == null) return null;
    if (pourOver ? plan.brews == 0 : plan.shots == 0) return null;
    return PlanDoseHint(beanId: id, pourOver: pourOver);
  }

  @override
  Widget build(BuildContext context) {
    final plan = BagPlanService.maybeOf(context)?.activeFor(beanId!);
    if (plan == null) return const SizedBox.shrink();
    final text = pourOver
        ? planDoseHint(plan.brewDose, plan.brews)
        : planDoseHint(plan.shotDose, plan.shots);
    return Text(
      text,
      key: const ValueKey('plan-dose-hint'),
      style: TextStyle(
        color: context.colors.accent,
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
    );
  }
}
