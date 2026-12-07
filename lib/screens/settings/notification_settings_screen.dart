import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/notification_settings.dart';
import '../../theme/app_theme.dart';
import 'settings_widgets.dart';

// Settings → Notifications: one card — the live status (the mini player in
// the notifications), then the alerts that ring once, off by default.
class NotificationSettingsScreen extends StatelessWidget {
  const NotificationSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<NotificationSettings>();
    final on = settings.enabled;
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.tileOuterMargin),
        children: [
          SettingsCard(
            children: [
              // What runs along: the live notification (mini player).
              SettingsGroup(
                children: [
                  SettingsSwitchRow(
                    title: 'Live status',
                    // iOS stops the app soon after it is left
                    // (services/machine_notifications.dart).
                    info: Platform.isIOS
                        ? 'iOS pauses bean\'d shortly after you switch '
                              'away. You still get a message when the machine '
                              'should be ready.'
                        : 'Shows heating and brewing in your notifications, '
                              'even with the app closed.',
                    value: on,
                    onChanged: settings.setEnabled,
                  ),
                ],
              ),
              // Extras that ring once.
              SettingsGroup(
                label: 'Alerts',
                info:
                    'An extra notification with sound when something '
                    'happens.',
                children: [
                  for (final alert in MachineAlert.values)
                    SettingsSwitchRow(
                      title: alert.label,
                      // How many filters left: right next to its switch.
                      trailing: alert == MachineAlert.filtersLow
                          ? _CountField(
                              key: const ValueKey('filters-low-at'),
                              value: settings.filtersLowAt,
                              enabled: on,
                              onChanged: settings.setFiltersLowAt,
                            )
                          : null,
                      value: settings.alerts.contains(alert),
                      onChanged: on ? (v) => settings.setAlert(alert, v) : null,
                    ),
                  SettingsSwitchRow(
                    title: 'Only when the app is closed',
                    value: settings.onlyWhenClosed,
                    onChanged: on && settings.alerts.isNotEmpty
                        ? settings.setOnlyWhenClosed
                        : null,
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

// A small number field (two digits), saved as you type.
class _CountField extends StatefulWidget {
  const _CountField({
    super.key,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final int value;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  State<_CountField> createState() => _CountFieldState();
}

class _CountFieldState extends State<_CountField> {
  late final _text = TextEditingController(text: '${widget.value}');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SizedBox(
      width: 44,
      child: TextField(
        controller: _text,
        enabled: widget.enabled,
        textAlign: TextAlign.center,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(2),
        ],
        style: TextStyle(
          color: widget.enabled ? colors.textPrimary : colors.textTertiary,
          fontSize: 15,
        ),
        decoration: const InputDecoration(
          isDense: true,
          contentPadding: EdgeInsets.symmetric(vertical: 6),
        ),
        onChanged: (t) {
          final n = int.tryParse(t);
          if (n != null) widget.onChanged(n);
        },
      ),
    );
  }
}
