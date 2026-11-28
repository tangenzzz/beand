import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../machines/gaggimate/gaggimate_service.dart';
import '../../services/app_settings.dart';
import '../../theme/app_theme.dart';
import '../../widgets/gaggimate_icons.dart';
import '../../widgets/machine_badge.dart';
import '../history/history_logic.dart';
import 'espresso_settings_screen.dart';
import 'pourover_settings_screen.dart';
import 'settings_widgets.dart';

// Settings → Home: each row starts with the History's machine badge
// (user 2026-11-28). One switch per view that shows or hides the matching
// pill at the top left of the Home tab. Pour Over and Espresso instead lead
// to their own pages (switch + profiles / display name).
class HomeSettingsScreen extends StatelessWidget {
  const HomeSettingsScreen({super.key});

  // The GaggiMate only keeps its connection while its pill is shown —
  // otherwise everyone without a GaggiMate would run a reconnect loop into
  // nothing (see main.dart).
  static void _setEnabled(BuildContext context, HomeMode mode, bool value) {
    context.read<AppSettings>().setHomeModeEnabled(mode, value);
    if (mode != HomeMode.gaggimate) return;
    final service = context.read<GaggiMateService>();
    value ? service.connect() : service.disconnect();
  }

  // The History's machine badge, so each view is recognised there.
  static Widget _badge(HomeMode mode) {
    final machine = shotMachineForHomeMode(mode);
    return MachineBadge(glyph: machine.glyph, color: machine.color, size: 20);
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    return Scaffold(
      appBar: AppBar(title: const Text('Home')),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.tileOuterMargin),
        children: [
          // One block: the views are siblings, no lines between them.
          SettingsCard(
            children: [
              SettingsGroup(
                label: 'Show on Home',
                children: [
                  for (final mode in const [
                    HomeMode.meticulous,
                    HomeMode.gaggimate,
                    HomeMode.pourOver,
                    HomeMode.espresso,
                  ])
                    // Pour Over has its own page (switch + profiles) — here
                    // only the way there.
                    if (mode == HomeMode.pourOver)
                      SettingsRow(
                        iconWidget: _badge(mode),
                        title: mode.label,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const PourOverSettingsScreen(),
                          ),
                        ),
                      )
                    // Espresso too: switch and the name on its pill.
                    else if (mode == HomeMode.espresso)
                      SettingsRow(
                        iconWidget: _badge(mode),
                        title: settings.homeModeName(mode),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const EspressoSettingsScreen(),
                          ),
                        ),
                      )
                    else
                      SettingsSwitchRow(
                        iconWidget: _badge(mode),
                        title: mode.label,
                        titleWidget: mode == HomeMode.gaggimate
                            ? GaggiMateWordmark(
                                height: 11,
                                color: context.colors.textPrimary,
                              )
                            : null,
                        value: settings.isHomeModeEnabled(mode),
                        onChanged: (value) => _setEnabled(context, mode, value),
                      ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
