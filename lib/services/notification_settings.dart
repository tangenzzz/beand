import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The machine notifications that can be switched one by one.
enum MachineAlert {
  preheatDone('Preheat done'),
  reached('Temperature reached'),
  stable('Stable'),
  shotDone('Shot done'),
  connectionLost('Connection lost'),
  // Not the machine's: a shot or brew left the bag (nearly) empty
  // (BagEmptyWatcher). Kept last, the notification ids follow the index.
  bagEmpty('Bag empty'),
  // Paper filters down to [filtersLowAt] (My Coffee Desk →
  // Filters → Stock). Last again: the ids follow the index.
  filtersLow('Filters low'),
  // A bag nearly empty: plans to finish it (BagPlanService). Last again.
  bagPlan('Finish the bag');

  const MachineAlert(this.label);
  final String label;
}

/// Settings → Notifications: the live status on/off, each alert, and
/// whether alerts come only while the app is closed. The live status is on
/// by default, the alerts are off (user decision 2026-10-21: the mini
/// player is enough for most).
class NotificationSettings extends ChangeNotifier {
  NotificationSettings({
    this.enabled = true,
    Set<MachineAlert>? alerts,
    this.onlyWhenClosed = false,
    this.filtersLowAt = defaultFiltersLowAt,
    this.prefs,
  }) : alerts = alerts ?? {};

  static const _enabledKey = 'notify.enabled';
  static const _onlyClosedKey = 'notify.onlyWhenClosed';
  static const _filtersLowAtKey = 'notify.filtersLowAt';

  /// „Filters low“ comes when this many are left (user 2026-12-07).
  static const defaultFiltersLowAt = 10;
  static String _alertKey(MachineAlert a) => 'notify.${a.name}';

  static Future<NotificationSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return NotificationSettings(
      enabled: prefs.getBool(_enabledKey) ?? true,
      alerts: {
        for (final a in MachineAlert.values)
          if (prefs.getBool(_alertKey(a)) ?? false) a,
      },
      onlyWhenClosed: prefs.getBool(_onlyClosedKey) ?? false,
      filtersLowAt: prefs.getInt(_filtersLowAtKey) ?? defaultFiltersLowAt,
      prefs: prefs,
    );
  }

  /// Where the switches are kept; null in tests.
  final SharedPreferences? prefs;

  /// Live status (the mini player); off = no alerts either.
  bool enabled;
  final Set<MachineAlert> alerts;

  /// Alerts only while the app is in the background (the status
  /// notification shows either way).
  bool onlyWhenClosed;

  /// Paper filters left at which „Filters low“ comes (Settings →
  /// Notifications, next to its switch).
  int filtersLowAt;

  bool wants(MachineAlert a) => enabled && alerts.contains(a);

  void setEnabled(bool value) {
    if (value == enabled) return;
    enabled = value;
    prefs?.setBool(_enabledKey, value);
    notifyListeners();
  }

  void setAlert(MachineAlert a, bool on) {
    if (on == alerts.contains(a)) return;
    on ? alerts.add(a) : alerts.remove(a);
    prefs?.setBool(_alertKey(a), on);
    notifyListeners();
  }

  void setOnlyWhenClosed(bool value) {
    if (value == onlyWhenClosed) return;
    onlyWhenClosed = value;
    prefs?.setBool(_onlyClosedKey, value);
    notifyListeners();
  }

  void setFiltersLowAt(int value) {
    if (value < 0 || value == filtersLowAt) return;
    filtersLowAt = value;
    prefs?.setInt(_filtersLowAtKey, value);
    notifyListeners();
  }
}
