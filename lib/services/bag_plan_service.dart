import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database.dart';
import '../models/bag_plan.dart';
import '../screens/beans/bean_stock.dart';
import 'app_settings.dart';
import 'connection_log.dart';

/// The plans to finish nearly empty bags (models/bag_plan.dart) for the
/// Beans tab, the one chosen per bag for the Pre-Shot and Pre-Brew cards,
/// and the "Finish the bag" notification when a shot or brew brings a bag
/// into reach of a plan.
///
/// A chosen plan is kept per bag on this device with the time it was
/// chosen; what is left of it (counts, doses) is worked out anew from the
/// grams left and the shots and brews since — so it counts down by itself.
class BagPlanService extends ChangeNotifier {
  BagPlanService({
    required this.database,
    required this.settings,
    this.prefs,
    this.onReady,
    DateTime Function()? now,
  }) : _now = now ?? (() => clock.now()) {
    _load();
  }

  final AppDatabase database;
  final AppSettings settings;
  final SharedPreferences? prefs;

  /// A bag just came into reach of [plans] (the notification).
  final Future<void> Function(Bean bean, List<BagPlan> plans)? onReady;
  final DateTime Function() _now;

  static const _chosenKey = 'bag_plans.chosen';
  static const _collapsedKey = 'bag_plans.collapsed';
  static const _seenKey = 'bag_plans.seen';

  /// A shot older than this is not "just made" (a sync, an import).
  static const recent = Duration(hours: 6);

  /// The service if there is one (not in some tests and previews).
  static BagPlanService? maybeOf(BuildContext context, {bool listen = true}) {
    try {
      return Provider.of<BagPlanService>(context, listen: listen);
    } on ProviderNotFoundException {
      return null;
    }
  }

  final _subs = <StreamSubscription<Object?>>[];
  List<BrewRecord>? _records;
  Map<int, double>? _usage;
  Map<int, Bean>? _beans;
  final _chosen = <int, ({BagPlan plan, DateTime at})>{};
  // Taken back plans: (bean, pour over) → when the plan had been chosen.
  final _takenBack = <(int, bool), DateTime>{};
  final _collapsed = <int>{};

  // Bags whose plans have shown up once: folding them stays.
  final _seen = <int>{};
  Set<int>? _inReach;

  void start() {
    _subs
      ..add(
        database.watchBrewHistory().listen((r) {
          _records = r;
          _changed();
        }),
      )
      ..add(
        database.watchBeanUsage().listen((u) {
          _usage = u;
          _changed();
        }),
      )
      ..add(
        database.watchBeans().listen((b) {
          _beans = {for (final bean in b) bean.id: bean};
          _changed();
        }),
      );
    settings.addListener(_changed);
  }

  @override
  void dispose() {
    settings.removeListener(_changed);
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  /// The bag's usual brew (most used profile or recipe).
  UsualBrew? usualOf(int beanId) =>
      usualBrew(_records?.where((r) => r.beanId == beanId) ?? const []);

  /// The usual pour over over all beans (plan B).
  UsualBrew? get usualPourOver =>
      usualBrew(_records?.where((r) => r.pourOver) ?? const []);

  /// Grams left in the bag; null without a weight or the stock display.
  double? leftOf(int beanId) {
    final bean = _beans?[beanId];
    final usage = _usage;
    if (bean == null || usage == null || !settings.showBeanStock) return null;
    if (bean.emptiedAt != null) return null;
    return beanRemaining(bean, usage);
  }

  /// Plans to finish the bag, empty while more than about five uses are
  /// left or with the plans switched off.
  List<BagPlan> plansFor(int beanId) {
    if (!settings.finishBags) return const [];
    final left = leftOf(beanId);
    final main = usualOf(beanId);
    if (left == null || main == null) return const [];
    return planBag(left, main, pourOver: usualPourOver);
  }

  /// The chosen plan with what is left of it, null if none (or done).
  BagPlan? activeFor(int beanId) {
    if (!settings.finishBags) return null;
    final chosen = _chosen[beanId];
    final left = leftOf(beanId);
    final main = usualOf(beanId);
    if (chosen == null || left == null || main == null) return null;
    final since = [
      for (final r in _records ?? const <BrewRecord>[])
        if (r.beanId == beanId && r.time.isAfter(chosen.at)) r,
    ];
    return replan(
      chosen.plan,
      left: left,
      shotsSince: since.where((r) => !r.pourOver).length,
      brewsSince: since.where((r) => r.pourOver).length,
      shot: main,
      brew: main.pourOver ? main : usualPourOver,
    );
  }

  PlanVariant? chosenVariant(int beanId) =>
      activeFor(beanId) == null ? null : _chosen[beanId]?.plan.variant;

  /// Chooses [plan] for the bag; the same one again takes it back.
  void choose(int beanId, BagPlan plan) {
    final active = activeFor(beanId);
    if (chosenVariant(beanId) == plan.variant) {
      final at = _chosen.remove(beanId)!.at;
      // Taken back: the Pre cards go back to their usual dose and grind,
      // even if they are not on screen right now (see [takeBack]).
      if (active != null && active.shots > 0) _takenBack[(beanId, false)] = at;
      if (active != null && active.brews > 0) _takenBack[(beanId, true)] = at;
    } else {
      _chosen[beanId] = (plan: plan, at: _now());
      _takenBack
        ..remove((beanId, false))
        ..remove((beanId, true));
    }
    _save();
    notifyListeners();
  }

  /// If the plan for [beanId] was taken back since the Pre-Shot
  /// ([pourOver] false) or Pre-Brew card last asked: when it had been
  /// chosen (shots since were made by the plan). Asking clears it.
  DateTime? takeBack(int beanId, {required bool pourOver}) =>
      _takenBack.remove((beanId, pourOver));

  bool collapsed(int beanId) => _collapsed.contains(beanId);

  void toggleCollapsed(int beanId) {
    _collapsed.contains(beanId)
        ? _collapsed.remove(beanId)
        : _collapsed.add(beanId);
    _saveCollapsed();
    notifyListeners();
  }

  void _saveCollapsed() =>
      prefs?.setStringList(_collapsedKey, [for (final id in _collapsed) '$id']);

  // Switched off (Settings → Beans → Bag level): chosen plans are taken
  // back, so the Pre cards return to their usual dose. Switched on again,
  // the first reading counts as known: no notification.
  void _switchedOff() {
    _inReach = null;
    if (_chosen.isEmpty) return;
    for (final MapEntry(key: id, value: c) in _chosen.entries) {
      if (c.plan.shots > 0) _takenBack[(id, false)] = c.at;
      if (c.plan.brews > 0) _takenBack[(id, true)] = c.at;
    }
    _chosen.clear();
    _save();
  }

  void _changed() {
    if (!settings.finishBags) {
      _switchedOff();
      notifyListeners();
      return;
    }
    notifyListeners();
    final records = _records, beans = _beans;
    if (records == null || _usage == null || beans == null) return;
    final now = {
      for (final id in beans.keys)
        if (plansFor(id).isNotEmpty) id,
    };
    final before = _inReach;
    _inReach = now;
    // Plans done or bags gone: forget the choice.
    final stale = [
      for (final id in _chosen.keys)
        if (activeFor(id) == null) id,
    ];
    if (stale.isNotEmpty) {
      stale.forEach(_chosen.remove);
      _save();
    }
    // Plans showing up for the first time are unfolded, whatever was
    // folded before; once seen, a fold stays.
    final first = now.difference(_seen);
    if (first.isNotEmpty) {
      _seen.addAll(first);
      prefs?.setStringList(_seenKey, [for (final id in _seen) '$id']);
      if (first.any(_collapsed.contains)) {
        _collapsed.removeAll(first);
        _saveCollapsed();
      }
    }
    // The first reading is what was there before: nothing just happened.
    if (before == null) return;
    final fresh = now.difference(before);
    for (final id in fresh) {
      final last = records
          .where((r) => r.beanId == id)
          .fold<DateTime?>(
            null,
            (t, r) => t == null || r.time.isAfter(t) ? r.time : t,
          );
      if (last == null || _now().difference(last) > recent) continue;
      ConnectionLog.write('beans', 'bag plan ready');
      unawaited(onReady?.call(beans[id]!, plansFor(id)));
    }
  }

  void _load() {
    final p = prefs;
    if (p == null) return;
    for (final id in p.getStringList(_collapsedKey) ?? const <String>[]) {
      if (int.tryParse(id) case final n?) _collapsed.add(n);
    }
    for (final id in p.getStringList(_seenKey) ?? const <String>[]) {
      if (int.tryParse(id) case final n?) _seen.add(n);
    }
    final raw = p.getString(_chosenKey);
    if (raw == null) return;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      for (final MapEntry(:key, :value) in map.entries) {
        final id = int.tryParse(key);
        final v = value as Map<String, dynamic>;
        final at = DateTime.tryParse(v['at'] as String? ?? '');
        if (id == null || at == null) continue;
        _chosen[id] = (
          plan: BagPlan(
            variant: v['v'] == 'b' ? PlanVariant.b : PlanVariant.a,
            shots: (v['shots'] as num?)?.toInt() ?? 0,
            shotDose: (v['shotDose'] as num?)?.toDouble() ?? 0,
            brews: (v['brews'] as num?)?.toInt() ?? 0,
            brewDose: (v['brewDose'] as num?)?.toDouble() ?? 0,
          ),
          at: at,
        );
      }
    } on Object catch (e) {
      debugPrint('Bag plans unreadable: $e');
    }
  }

  void _save() {
    prefs?.setString(
      _chosenKey,
      jsonEncode({
        for (final MapEntry(:key, :value) in _chosen.entries)
          '$key': {
            'v': value.plan.variant.name,
            'shots': value.plan.shots,
            'shotDose': value.plan.shotDose,
            'brews': value.plan.brews,
            'brewDose': value.plan.brewDose,
            'at': value.at.toIso8601String(),
          },
      }),
    );
  }
}

String _g(double g) {
  final r = (g * 10).round() / 10;
  return r % 1 == 0 ? r.toStringAsFixed(0) : r.toStringAsFixed(1);
}

/// "3 × 19 g", "2 × 19 g + 20 g", "1 × 19 g · 6 g stay".
String planLabel(BagPlan p) {
  final parts = [
    if (p.shots > 0) '${p.shots} × ${_g(p.shotDose)} g',
    if (p.brews > 0)
      p.shots > 0
          ? (p.brews == 1
                ? '${_g(p.brewDose)} g'
                : '${p.brews} × ${_g(p.brewDose)} g')
          : '${p.brews} × ${_g(p.brewDose)} g',
  ];
  return parts.join(' + ');
}

/// Grams as the plans show them (one decimal at most).
String planGrams(double g) => _g(g);

/// What a plan is: "Meticulous · Slow Bloom", "Pour over · V60 · 251 g
/// water · 1:16", "Meticulous + pour over · V60 · 320 g water · 1:16",
/// "… · 6 g stay".
///
/// Without [place] the machine words are left out (the Beans tab shows
/// [planPlaces] as badges instead).
String planDetails(
  BagPlan p,
  UsualBrew? main,
  UsualBrew? pourOver, {
  bool place = true,
}) {
  final brew = (main?.pourOver ?? false) ? main : pourOver;
  final water = p.brews > 0 && brew?.ratio != null
      ? '${_g(p.brewDose * brew!.ratio!)} g water · 1:${_g(brew.ratio!)}'
      : null;
  final where = !place || main == null ? null : brewPlaceLabel(main);
  final parts = <String>[
    if (p.shots > 0 && p.brews > 0) ...[
      if (place) '${where ?? 'Espresso'} + pour over',
      ?brew?.profile,
    ] else ...[
      ?where,
      ?main?.profile,
    ],
    ?water,
    if (p.leftOver >= 0.5) '${_g(p.leftOver)} g stay',
  ];
  return parts.join(' · ');
}

/// Where a plan is brewed, as Shots.machine keys ('meticulous',
/// 'gaggimate', 'espresso', 'pourover'): the usual place, plus 'pourover'
/// when espresso ends in a pour over.
List<String> planPlaces(BagPlan p, UsualBrew? main) {
  if (main == null) return const [];
  final usual = main.pourOver
      ? 'pourover'
      : switch (main.machine) {
          'meticulous' || 'gaggimate' => main.machine!,
          _ => 'espresso',
        };
  return [
    if (p.shots > 0 || main.pourOver) usual,
    if (p.brews > 0 && !main.pourOver) 'pourover',
  ];
}

/// The notification text: one line per plan, "A: 4 × 18.5 g · Meticulous ·
/// Slow Bloom".
String planNotificationText(
  List<BagPlan> plans,
  UsualBrew? main,
  UsualBrew? pourOver,
) => [
  for (final p in plans)
    '${p.variant.name.toUpperCase()}: ${planLabel(p)} · '
        '${planDetails(p, main, pourOver)}',
].join('\n');
