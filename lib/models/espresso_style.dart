import '../database/database.dart';
import 'profile_detail.dart';
import 'shot_facts.dart';

// Which kind of espresso a profile brews — read from its stages, the same
// for the Meticulous and the GaggiMate (both arrive as a ProfileDetail).
//
// The families follow the usual way of talking about modern espresso:
//  * Lever: a short soak, then a firm pressure peak that falls off.
//  * Blooming: the puck rests with (almost) no flow before the extraction.
//  * Turbo: coarse and fast — 4 ml/s or more through an open bed, low
//    pressure, short. Also pressure-driven: the whole extraction at about
//    6 bar with a ratio of 1:2.5 or more (the "Turbo Shot" blueprint of
//    meticulous-mcp: 6 bar, taper to 3, 1:3).
//  * Allongé: a long ratio, 1:4 and beyond.
//  * Standard: everything else (flat 9 bar, simple flow profiles).
//
// A shot gets the style of the profile it was brewed with; its real dose
// and yield can turn it into an allongé.

enum EspressoStyle {
  standard('Standard'),
  lever('Lever'),
  blooming('Blooming'),
  turbo('Turbo'),
  allonge('Allongé');

  const EspressoStyle(this.label);

  final String label;
}

/// Ratio (yield / dose) from which a shot is an allongé.
const allongeMinRatio = 4.0;

/// Dose assumed for a profile on its own: profiles carry a yield, no dose.
const assumedDoseGrams = 18.0;

/// From this flow (ml/s) in the extraction a profile is a turbo.
const turboMinFlow = 4.0;

/// A turbo extracts at low pressure; a pressure ceiling above this is a
/// regular flow profile that happens to start fast.
const turboMaxPressure = 7.0;

/// A pressure-driven turbo never goes above this (bar) during the
/// extraction...
const turboMaxPeakPressure = 6.5;

/// ...and pulls a ratio of at least this — 6 bar for a 1:2 shot is just a
/// gentle espresso.
const turboMinRatio = 2.5;

/// Below this pressure (bar) a pressure stage only wets the puck; its flow
/// ceiling says nothing about the extraction.
const infusionMaxPressure = 4.0;

/// Up to this flow (ml/s) — or pump power (%) — a stage lets the puck rest.
const bloomMaxFlow = 0.5;
const bloomMaxPower = 5.0;

/// A resting stage this long (s) or longer is a bloom, not a short pause
/// between two ramps.
const bloomMinSeconds = 4.0;

/// A lever profile peaks at this pressure (bar) or higher...
const leverMinPeak = 7.0;

/// ...and lets it fall by at least this much (bar) afterwards.
const leverMinDecline = 2.5;

/// Stages that only fill or wet the puck — their fast flow is not the
/// extraction.
final _fillName = RegExp(
  r'fill|wet|saturat|flush|pre-?inf|pi\b|soak|bloom|rest|pause',
  caseSensitive: false,
);
final _bloomName = RegExp(r'bloom|soak|rest\b|pause', caseSensitive: false);

/// The style a profile brews. [dose] is the dose actually used (a shot);
/// without it [assumedDoseGrams] stands in. [yieldGrams] overrides the
/// profile's target weight (a shot's real yield).
EspressoStyle espressoStyleOf(
  ProfileDetail profile, {
  double? dose,
  double? yieldGrams,
}) {
  // The author's own word wins: a profile called "Turbo" is one, whatever
  // its numbers say.
  final named = _styleFromName(profile.name);
  final ratio = _ratio(yieldGrams ?? profile.finalWeight, dose);
  // A real shot that ran long is an allongé, whatever the profile intended.
  if (yieldGrams != null && dose != null && ratio != null) {
    if (ratio >= allongeMinRatio) return EspressoStyle.allonge;
  }
  if (named != null) return named;
  if (ratio != null && ratio >= allongeMinRatio) return EspressoStyle.allonge;

  final stages = profile.stages;
  if (_hasBloom(stages)) return EspressoStyle.blooming;
  if (_isTurbo(stages) || _isLowPressureTurbo(stages, ratio)) {
    return EspressoStyle.turbo;
  }
  if (_isLever(stages)) return EspressoStyle.lever;
  return EspressoStyle.standard;
}

EspressoStyle? _styleFromName(String name) {
  final n = name.toLowerCase();
  if (n.contains('allong')) return EspressoStyle.allonge;
  if (n.contains('turbo')) return EspressoStyle.turbo;
  if (n.contains('bloom')) return EspressoStyle.blooming;
  if (n.contains('lever')) return EspressoStyle.lever;
  return null;
}

double? _ratio(double? yieldGrams, double? dose) {
  final d = dose ?? assumedDoseGrams;
  if (yieldGrams == null || yieldGrams <= 0 || d <= 0) return null;
  return yieldGrams / d;
}

double? _maxSetpoint(ProfileStage s) {
  final ys = s.points.map((p) => p.y).whereType<double>();
  return ys.isEmpty ? null : ys.reduce((a, b) => a > b ? a : b);
}

double? _limit(ProfileStage s, String type) {
  for (final l in s.limits) {
    if (l.type == type) return l.value.value;
  }
  return null;
}

/// The stage's own duration, if it ends on time: the time exit or, without
/// one, the length of its curve.
double? _seconds(ProfileStage s) {
  for (final t in s.exitTriggers) {
    if (t.type == 'time' && t.relative && t.value.value != null) {
      return t.value.value;
    }
  }
  return s.curveSeconds;
}

/// A resting stage between filling and extraction: never the first (that
/// is the fill) and never the last (something has to extract afterwards).
bool _hasBloom(List<ProfileStage> stages) {
  for (var i = 1; i < stages.length - 1; i++) {
    final s = stages[i];
    if (_bloomName.hasMatch(s.name)) return true;
    final max = _maxSetpoint(s);
    if (max == null) continue;
    final resting =
        (s.type == 'flow' && max <= bloomMaxFlow) ||
        (s.type == 'power' && max <= bloomMaxPower);
    if (!resting) continue;
    final secs = _seconds(s);
    // Without a time exit it rests until pressure or weight says so —
    // long enough to count.
    if (secs == null || secs >= bloomMinSeconds) return true;
  }
  return false;
}

/// An extraction stage at 4 ml/s or more under a low pressure ceiling.
bool _isTurbo(List<ProfileStage> stages) {
  for (var i = 0; i < stages.length; i++) {
    final s = stages[i];
    if (_fillName.hasMatch(s.name)) continue;
    // Ramps of a fraction of a second only bridge two stages.
    final secs = _seconds(s);
    if (secs != null && secs < 2) continue;
    // Fast stages that end once pressure builds are filling the basket.
    if (s.exitTriggers.any((t) => t.type == 'pressure')) continue;
    final double? flow;
    final double? pressure;
    if (s.type == 'flow') {
      flow = _maxSetpoint(s);
      pressure = _limit(s, 'pressure');
    } else if (s.type == 'pressure') {
      flow = _limit(s, 'flow');
      pressure = _maxSetpoint(s);
      if (pressure == null || pressure < infusionMaxPressure) continue;
    } else {
      continue;
    }
    if (flow == null || flow < turboMinFlow) continue;
    if (pressure != null && pressure > turboMaxPressure) continue;
    return true;
  }
  return false;
}

/// Extraction driven by pressure, never above 6.5 bar, and a long enough
/// ratio — a turbo without a flow target.
bool _isLowPressureTurbo(List<ProfileStage> stages, double? ratio) {
  if (ratio == null || ratio < turboMinRatio) return false;
  var extracts = false;
  for (final s in stages) {
    if (s.type != 'pressure') continue;
    final max = _maxSetpoint(s);
    if (max == null) continue;
    if (max > turboMaxPeakPressure) return false;
    if (max >= infusionMaxPressure && !_fillName.hasMatch(s.name)) {
      extracts = true;
    }
  }
  return extracts;
}

/// A pressure peak of 7 bar or more that falls by 2.5 bar or more later on
/// — within a stage or over the following pressure stages.
bool _isLever(List<ProfileStage> stages) {
  double? peak;
  for (final s in stages) {
    if (s.type != 'pressure') continue;
    for (final p in s.points) {
      final y = p.y;
      if (y == null) continue;
      if (peak != null && peak >= leverMinPeak && peak - y >= leverMinDecline) {
        return true;
      }
      if (peak == null || y > peak) peak = y;
    }
  }
  return false;
}

/// The style of a brewed shot: its profile (as stored at brew time) with
/// the shot's real dose and yield. Null for pour over and for shots
/// without a readable profile.
Future<EspressoStyle?> espressoStyleOfShot(AppDatabase db, Shot shot) async {
  if (shot.machine == 'pourover') return null;
  final json = await profileJsonForShot(db, shot);
  final profile = parseShotProfile(json.json);
  if (profile == null) return null;
  return espressoStyleOf(
    profile,
    dose: shot.doseGrams,
    yieldGrams: shot.finalWeight,
  );
}
