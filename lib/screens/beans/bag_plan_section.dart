import 'package:flutter/material.dart';

import '../../models/bag_plan.dart';
import '../../services/bag_plan_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_button.dart';

/// Under a nearly empty bag in the Beans tab: "Finish the bag", folding
/// open and shut, with plan A (as the bean is usually brewed) and plan B
/// (the last one a pour over). Tapping a pill chooses the plan — the Pre
/// cards then show its dose and count next to the dose — tapping it again
/// takes it back. Nothing while no plan fits.
class BagPlanSection extends StatelessWidget {
  const BagPlanSection({super.key, required this.beanId});

  final int beanId;

  @override
  Widget build(BuildContext context) {
    final service = BagPlanService.maybeOf(context);
    if (service == null) return const SizedBox.shrink();
    final plans = service.plansFor(beanId);
    if (plans.isEmpty) return const SizedBox.shrink();
    final colors = context.colors;
    final open = !service.collapsed(beanId);
    final chosen = service.chosenVariant(beanId);
    final main = service.usualOf(beanId);
    final pourOver = service.usualPourOver;
    // Lined up under the text, right of the photo (as "Same as last").
    const indent = AppSpacing.dividerInset + 70;
    return Padding(
      padding: const EdgeInsets.fromLTRB(indent, 0, AppSpacing.dividerInset, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            key: ValueKey('bag-plan-toggle-$beanId'),
            onTap: () => service.toggleCollapsed(beanId),
            child: SizedBox(
              height: 30,
              child: Row(
                children: [
                  Text(
                    chosen == null
                        ? 'Finish the bag'
                        : 'Finish the bag · plan ${chosen.name.toUpperCase()}',
                    style: TextStyle(
                      color: chosen == null
                          ? colors.textSecondary
                          : colors.accent,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    open ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: colors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          if (open)
            for (final plan in plans)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    SizedBox(
                      height: 30,
                      child: AppButton(
                        key: ValueKey('bag-plan-$beanId-${plan.variant.name}'),
                        label: planLabel(plan),
                        expand: false,
                        height: 30,
                        variant: chosen == plan.variant
                            ? AppButtonVariant.primary
                            : AppButtonVariant.neutral,
                        onPressed: () => service.choose(beanId, plan),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _what(plan, main, pourOver),
                        style: TextStyle(
                          color: colors.textTertiary,
                          fontSize: 11,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  // "Espresso · Slow Bloom", "Pour over · V60 · 251 g water · 1:16",
  // "+ pour over · 320 g water · 1:16", "· 6 g stay".
  static String _what(BagPlan p, UsualBrew? main, UsualBrew? pourOver) {
    final brew = main?.pourOver ?? false ? main : pourOver;
    final water = p.brews > 0 && brew?.ratio != null
        ? '${planGrams(p.brewDose * brew!.ratio!)} g water · '
              '1:${planGrams(brew.ratio!)}'
        : null;
    final parts = <String>[
      if (p.shots > 0 && p.brews > 0) ...[
        'Espresso + pour over',
        ?brew?.profile,
      ] else if (p.brews > 0) ...[
        'Pour over',
        ?main?.profile,
      ] else ...[
        'Espresso',
        ?main?.profile,
      ],
      ?water,
      if (p.leftOver >= 0.5) '${planGrams(p.leftOver)} g stay',
    ];
    return parts.join(' · ');
  }
}
