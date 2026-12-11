import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../scale/brew_scale.dart';

/// Steps before a Pour Over brew on the Meticulous' scale, like the
/// machine's own Pour Over mode on the dial: server on → tare → brewer on →
/// tare → coffee in → tare. A chain with a weighed distributor (Melodrip &
/// co.) adds a fourth: distributor on the coffee → tare.
enum SetupStep { server, brewer, coffee, distributor, done }

/// A distributor that goes on the coffee before the water.
typedef SetupDistributor = ({String name, double grams});

enum SetupStatus {
  /// Waiting for the load of this step.
  waiting,

  /// Tare sent, waiting for the machine.
  taring,

  /// Tare failed — tap Tare to try again.
  tareFailed,
}

/// Runs the setup steps on the scale readings. Advances by itself once the
/// weight is steady with the expected load; Tare (command row) records the
/// current step right away (e.g. a brewer built into the server adds
/// nothing).
///
/// Used with the Meticulous' scale in "Scale only" mode: the app leads and
/// tares by itself (the machine's dial is not used then).
class PourOverSetup extends ChangeNotifier {
  PourOverSetup({required this.tare, this.distributor});

  /// Tares the scale; throws if it failed.
  final Future<void> Function() tare;

  /// The distributor of the chosen chain, if it has one with a weight —
  /// asked when the coffee is in (the chain may change on the way: the
  /// brewer picks it).
  final SetupDistributor? Function()? distributor;

  /// The distributor the running step waits for.
  SetupDistributor? _awaited;
  SetupDistributor? get awaitedDistributor =>
      _step == SetupStep.distributor ? _awaited : null;

  /// Steady = the readings of the last [steadyWindow] stay within
  /// [steadyBand] (Meticulous noise idle: ±0.03 g).
  static const steadyWindow = Duration(milliseconds: 900);
  static const steadyBand = 0.3;

  /// Load change that counts as "server placed" — a server always weighs
  /// more, and small bumps on the tray must not count.
  static const serverMinLoad = 20.0;

  /// Same threshold as the dial for a brewer on top (SETUP_LOAD_CHANGE_G).
  static const brewerMinLoad = 1.2;

  /// Coffee: the dial accepts 5–40 g.
  static const coffeeMin = 5.0;
  static const coffeeMax = 60.0;

  /// The coffee is what was weighed in, not what Pre Brew suggested (user
  /// 2026-11-05): the step ends once the weight has rested this long after
  /// the last spoonful, on top of [steadyWindow].
  static const coffeeSettle = Duration(milliseconds: 2500);

  SetupStep _step = SetupStep.server;
  SetupStep get step => _step;

  SetupStatus _status = SetupStatus.waiting;
  SetupStatus get status => _status;

  bool get done => _step == SetupStep.done;

  /// 1-based step for "2/3".
  int get stepNumber => _step.index + 1;

  /// 3, or 4 with a distributor.
  int get stepCount =>
      _step == SetupStep.distributor || distributor?.call() != null ? 4 : 3;

  double? serverG;
  double? brewerG;
  double? coffeeG;
  double? distributorG;

  /// The coffee on the scale right now, while it is being weighed in.
  double? liveCoffeeG;
  ({int ms, double g})? _coffeePlateau;

  double? _baseline;
  double? _last;
  final _window = <({int ms, double g})>[];

  void restart() {
    _step = SetupStep.server;
    _status = SetupStatus.waiting;
    serverG = brewerG = coffeeG = liveCoffeeG = distributorG = null;
    _awaited = null;
    _coffeePlateau = null;
    _baseline = null;
    _window.clear();
    notifyListeners();
  }

  void skip() {
    _step = SetupStep.done;
    _status = SetupStatus.waiting;
    notifyListeners();
  }

  /// Back from a pause (view left): the baseline of the server step may be
  /// outdated.
  void resume() {
    _baseline = null;
    _window.clear();
  }

  bool get _steady {
    if (_window.length < 3) return false;
    if (_window.last.ms - _window.first.ms <
        steadyWindow.inMilliseconds - 150) {
      return false;
    }
    var lo = double.infinity, hi = -double.infinity;
    for (final p in _window) {
      lo = math.min(lo, p.g);
      hi = math.max(hi, p.g);
    }
    return hi - lo <= steadyBand;
  }

  void feed(ScaleReading r) {
    if (done) return;
    _last = r.grams;
    final ms = r.at.millisecondsSinceEpoch;
    _window.add((ms: ms, g: r.grams));
    while (_window.length > 2 &&
        ms - _window.first.ms > steadyWindow.inMilliseconds) {
      _window.removeAt(0);
    }
    if (_status != SetupStatus.waiting || !_steady) {
      _coffeePlateau = null;
      return;
    }
    final g = r.grams;
    // The piece of the step before was taken off again (another brewer
    // after all): the weight sits that far below zero → tare and wait for
    // it again (user 2026-11-04).
    final previous = _previousWeight;
    if (previous != null &&
        previous >= brewerMinLoad &&
        (g + previous).abs() <= math.max(takenOffBand, previous * 0.05)) {
      unawaited(_stepBack());
      return;
    }
    switch (_step) {
      case SetupStep.server:
        // Baseline = lowest steady value: whatever stood on the scale
        // before (last brew) is taken off first.
        final base = _baseline;
        if (base == null || g < base) {
          _baseline = g;
          return;
        }
        if (g - base >= serverMinLoad) unawaited(confirm());
      case SetupStep.brewer:
        if (g >= brewerMinLoad) unawaited(confirm());
      case SetupStep.coffee:
        if (g < coffeeMin || g > coffeeMax) {
          _coffeePlateau = null;
          return;
        }
        final plateau = _coffeePlateau;
        if (plateau == null || (g - plateau.g).abs() > steadyBand) {
          _coffeePlateau = (ms: ms, g: g);
          liveCoffeeG = g;
          notifyListeners();
        } else if (ms - plateau.ms >= coffeeSettle.inMilliseconds) {
          unawaited(confirm());
        }
      case SetupStep.distributor:
        // Only its own weight: water poured right away is no distributor
        // (Tare records it anyway, Start Brew skips it).
        final w = _awaited?.grams;
        if (w != null && (g - w).abs() <= distributorTolerance(w)) {
          unawaited(confirm());
        }
      case SetupStep.done:
        break;
    }
  }

  /// Like a brewer's weight (GearStore.brewerByWeight): 3 g or 3 %.
  static double distributorTolerance(double grams) =>
      math.max(3.0, grams * 0.03);

  void _record(double g) {
    switch (_step) {
      case SetupStep.server:
        serverG = math.max(0, g - (_baseline ?? 0));
      case SetupStep.brewer:
        brewerG = math.max(0, g);
      case SetupStep.coffee:
        coffeeG = math.max(0, g);
        liveCoffeeG = null;
      case SetupStep.distributor:
        distributorG = math.max(0, g);
      case SetupStep.done:
        break;
    }
  }

  /// Tolerance for "the last piece came off again" (scale noise, a drop of
  /// water from a wet filter).
  static const takenOffBand = 2.0;

  /// What the step before put on the scale.
  double? get _previousWeight => switch (_step) {
    SetupStep.brewer => serverG,
    SetupStep.coffee => brewerG,
    _ => null,
  };

  /// Back to the step before: tare (the piece is off), forget its weight.
  Future<void> _stepBack() async {
    if (_status == SetupStatus.taring || _step.index == 0) return;
    _status = SetupStatus.taring;
    notifyListeners();
    try {
      await tare();
    } catch (_) {
      _status = SetupStatus.tareFailed;
      notifyListeners();
      return;
    }
    _step = SetupStep.values[_step.index - 1];
    switch (_step) {
      case SetupStep.server:
        serverG = null;
        // Tared with the scale empty: that's the baseline now.
        _baseline = 0;
      case SetupStep.brewer:
        brewerG = null;
      case _:
        break;
    }
    liveCoffeeG = null;
    _coffeePlateau = null;
    _status = SetupStatus.waiting;
    _window.clear();
    notifyListeners();
  }

  /// Weight on the scale that belongs to the setup (brewer, coffee and a
  /// distributor) — the
  /// zero after the last step sits on top of it.
  double get setupG => (brewerG ?? 0) + (coffeeG ?? 0) + (distributorG ?? 0);

  /// Records the current step with the current weight and tares.
  Future<void> confirm() async {
    if (done || _status == SetupStatus.taring) return;
    _record(_last ?? 0);
    _status = SetupStatus.taring;
    notifyListeners();
    try {
      await tare();
    } catch (_) {
      _status = SetupStatus.tareFailed;
      notifyListeners();
      return;
    }
    _status = SetupStatus.waiting;
    _window.clear();
    var next = SetupStep.values[_step.index + 1];
    if (next == SetupStep.distributor) {
      _awaited = distributor?.call();
      if (_awaited == null) next = SetupStep.done;
    }
    _step = next;
    notifyListeners();
  }

  /// What the brew saves (local only, see PourOverBrewService._save).
  Map<String, Object?> toJson() => {
    'serverG': serverG,
    'brewerG': brewerG,
    'coffeeG': coffeeG,
    if (distributorG != null) 'distributorG': distributorG,
  };
}
