import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../database/database.dart';
import '../../models/dial_in.dart';
import '../../services/dial_in_source.dart';
import '../../theme/app_theme.dart';
import '../../widgets/machine_badge.dart';
import '../history/history_logic.dart';
import 'dial_in_screen.dart';

/// The coffee's dial-ins, one row per profile (newest shot first), under
/// the bags on the coffee screen, without a tile. Nothing without shots.
class DialInCoffeeCard extends StatefulWidget {
  const DialInCoffeeCard({
    super.key,
    required this.coffeeKey,
    required this.coffeeName,
  });

  final String coffeeKey;
  final String coffeeName;

  @override
  State<DialInCoffeeCard> createState() => _DialInCoffeeCardState();
}

class _DialInCoffeeCardState extends State<DialInCoffeeCard> {
  late Stream<List<DialInSeries>> _stream = _watch();

  Stream<List<DialInSeries>> _watch() =>
      watchDialIns(context.read<AppDatabase>(), widget.coffeeKey);

  @override
  void didUpdateWidget(DialInCoffeeCard old) {
    super.didUpdateWidget(old);
    if (old.coffeeKey != widget.coffeeKey) _stream = _watch();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return StreamBuilder<List<DialInSeries>>(
      stream: _stream,
      builder: (context, snap) {
        final all = snap.data ?? const <DialInSeries>[];
        if (all.isEmpty) return const SizedBox.shrink();
        // No tile of its own: a plain section on the page background.
        return Padding(
          key: const ValueKey('dial-in-card'),
          padding: const EdgeInsets.only(top: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Text(
                  'Dial-in',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              for (var i = 0; i < all.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    indent: AppSpacing.dividerInset,
                    endIndent: AppSpacing.dividerInset,
                    color: colors.divider,
                  ),
                InkWell(
                  key: ValueKey('dial-in-row-${all[i].profileKey}'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => DialInScreen(
                        coffeeKey: widget.coffeeKey,
                        profileKey: all[i].profileKey,
                        coffeeName: widget.coffeeName,
                      ),
                    ),
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
                      child: Row(
                        children: [
                          // Which machine: the badge from the History.
                          Builder(
                            builder: (context) {
                              final m = ShotMachine.fromKey(all[i].machine);
                              return MachineBadge(
                                glyph: m.glyph,
                                color: m.color,
                                size: 20,
                              );
                            },
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  dialInTitle(all[i]),
                                  style: TextStyle(
                                    color: colors.textPrimary,
                                    fontSize: 15,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                DialInStatusText(
                                  series: all[i],
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right, color: colors.textTertiary),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 6),
            ],
          ),
        );
      },
    );
  }
}
