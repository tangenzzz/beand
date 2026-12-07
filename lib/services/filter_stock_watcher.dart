import 'dart:async';

import 'package:clock/clock.dart';

import '../database/database.dart';
import '../models/gear.dart';
import 'connection_log.dart';
import 'gear_store.dart';

/// Shots and brews with [gear] since its stock was entered.
int usedFromStock(Gear gear, Iterable<GearShot> shots) => shots
    .where((s) => s.gearIds.contains(gear.id) && gear.takesFromStock(s.time))
    .length;

/// What is left of [gear]'s stock, null without one.
int? stockLeftOf(Gear gear, Iterable<GearShot> shots) =>
    gear.stockLeft(usedFromStock(gear, shots));

/// Counts paper filters down: every shot or brew whose brew chain holds a
/// filter with a stock (My Coffee Desk) takes one, and when one is down to
/// the set number it says so once through [onLow] (the "Filters low" notification).
///
/// The count is worked out from the shots since the stock was entered
/// ([Gear.stockSince]), never written back — so two devices that sync the
/// same shots agree and nothing is taken twice. Entering the stock again
/// starts anew.
///
/// Only a drop counts, and only from a recent shot: the first reading, a
/// sync bringing in old shots or a new stock entry say nothing.
class FilterStockWatcher {
  FilterStockWatcher({
    required this.database,
    required this.gear,
    this.onLow,
    int Function()? lowAt,
    DateTime Function()? now,
  }) : _lowAt = lowAt ?? (() => defaultLowAt),
       _now = now ?? (() => clock.now());

  final AppDatabase database;
  final GearStore gear;
  final Future<void> Function(Gear gear, int left)? onLow;
  final DateTime Function() _now;

  /// Down to this many: the notification (Settings → Notifications, next
  /// to „Filters low“; 10 by default).
  final int Function() _lowAt;
  static const defaultLowAt = 10;

  /// A shot older than this is not "just made" (a sync, an import).
  static const recent = Duration(hours: 6);

  StreamSubscription<List<GearShot>>? _sub;
  List<GearShot>? _shots;
  Map<String, int> _left = {};
  Future<void> _running = Future.value();

  void start() {
    _stampLegacy();
    gear.addListener(_onGear);
    _sub = database.watchGearShots().listen(
      (shots) => _running = _running.then((_) => _check(shots)),
    );
  }

  /// Done with every change seen so far (tests).
  Future<void> get idle => _running;

  Future<void> dispose() async {
    gear.removeListener(_onGear);
    await _sub?.cancel();
  }

  Iterable<Gear> get _stocked => gear.gear.where((g) => g.stock != null);

  Map<String, int> _leftNow(List<GearShot> shots) => {
    for (final g in _stocked) g.id: stockLeftOf(g, shots)!,
  };

  // A stock entered or changed: the new numbers are the starting point,
  // without a notification.
  void _onGear() {
    _stampLegacy();
    final shots = _shots;
    if (shots != null) _left = _leftNow(shots);
  }

  // Stock entered before counting existed: counts from now on.
  void _stampLegacy() {
    for (final g in _stocked.toList()) {
      if (g.stockSince != null) continue;
      gear.save(
        g.copyWith(
          specs: {...g.specs, Gear.stockSinceKey: _now().toIso8601String()},
        ),
      );
    }
  }

  Future<void> _check(List<GearShot> shots) async {
    final first = _shots == null;
    _shots = shots;
    final before = _left;
    _left = _leftNow(shots);
    if (first) return;
    final lowAt = _lowAt();
    for (final g in _stocked) {
      final was = before[g.id];
      final left = _left[g.id]!;
      if (was == null || was <= lowAt || left > lowAt) continue;
      final last = shots.lastWhere(
        (s) => s.gearIds.contains(g.id),
        orElse: () => GearShot(gearIds: const {}, time: DateTime(0)),
      );
      if (_now().difference(last.time) > recent) continue;
      ConnectionLog.write('gear', 'filters low ($left left)');
      await onLow?.call(g, left);
    }
  }
}
