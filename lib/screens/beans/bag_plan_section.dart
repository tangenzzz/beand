import 'package:flutter/material.dart';

import '../../services/bag_plan_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_button.dart';
import '../../widgets/machine_badge.dart';
import '../history/history_logic.dart';

/// Plans to finish a nearly empty bag, in the Beans tab right under the
/// bean's origin line: plan A (as the bean is usually brewed) and plan B
/// (the last one a pour over), each a pill with what it is beside it.
/// Tapping a pill chooses the plan — the Pre cards then show its dose and
/// count next to the dose — tapping it again takes it back. Folded away
/// with [BagPlanToggle] under the freshness ring.
class BagPlanPills extends StatelessWidget {
  const BagPlanPills({super.key, required this.beanId});

  final int beanId;

  @override
  Widget build(BuildContext context) {
    final service = BagPlanService.maybeOf(context);
    if (service == null || service.collapsed(beanId)) {
      return const SizedBox.shrink();
    }
    final plans = service.plansFor(beanId);
    if (plans.isEmpty) return const SizedBox.shrink();
    final colors = context.colors;
    final chosen = service.chosenVariant(beanId);
    final main = service.usualOf(beanId);
    final pourOver = service.usualPourOver;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final plan in plans)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  SizedBox(
                    height: 28,
                    child: AppButton(
                      key: ValueKey('bag-plan-$beanId-${plan.variant.name}'),
                      label: planLabel(plan),
                      expand: false,
                      height: 28,
                      variant: chosen == plan.variant
                          ? AppButtonVariant.primary
                          : AppButtonVariant.neutral,
                      onPressed: () => service.choose(beanId, plan),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          // The machine as its History badge, not a word.
                          for (final key in planPlaces(plan, main)) ...[
                            WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: _badge(key),
                              ),
                            ),
                          ],
                          TextSpan(
                            text: planDetails(
                              plan,
                              main,
                              pourOver,
                              place: false,
                            ),
                          ),
                        ],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.textTertiary,
                        fontSize: 11,
                        height: 1.25,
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
}

Widget _badge(String machine) {
  final m = ShotMachine.fromKey(machine);
  return MachineBadge(
    key: ValueKey('bag-plan-badge-$machine'),
    glyph: m.glyph,
    color: m.color,
    size: 14,
  );
}

/// Under the freshness ring: folds the plans ([BagPlanPills]) open and
/// shut.
/// Nothing while the bag has no plans.
class BagPlanToggle extends StatelessWidget {
  const BagPlanToggle({super.key, required this.beanId});

  final int beanId;

  @override
  Widget build(BuildContext context) {
    final service = BagPlanService.maybeOf(context);
    if (service == null || service.plansFor(beanId).isEmpty) {
      return const SizedBox.shrink();
    }
    final open = !service.collapsed(beanId);
    final chosen = service.chosenVariant(beanId) != null;
    // Ring (40), gap (3) and arrow (13) are as high as the photo (56):
    // folded, the row is as low as the others. No ink: a splash lit up a
    // stripe at the screen edge.
    return Semantics(
      button: true,
      label: open ? 'Hide plans' : 'Show plans to finish the bag',
      child: GestureDetector(
        key: ValueKey('bag-plan-toggle-$beanId'),
        behavior: HitTestBehavior.opaque,
        onTap: () => service.toggleCollapsed(beanId),
        child: SizedBox(
          width: 40,
          height: 13,
          // As large as the other fold arrows (20); the chevron itself is
          // only a few px high, so it fits the 13 px slot.
          child: OverflowBox(
            maxHeight: 20,
            child: Icon(
              open ? Icons.expand_less : Icons.expand_more,
              size: 20,
              color: chosen
                  ? context.colors.accent
                  : context.colors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
