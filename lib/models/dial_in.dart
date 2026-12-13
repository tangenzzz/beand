import 'dart:convert';

import '../database/database.dart';
import 'shot_rating.dart';

// Dial-in: the shots of one coffee (all its bags) with one profile, in brew
// order, and what was changed from one shot to the next. Built on demand
// from the shots table — no table of its own.

/// One row of the chart stack. [isSetting]: a value the user sets before the
/// shot (drawn as steps, counted as a change); otherwise a result.
enum DialInMetric {
  // Settings first (what was set), then results (what came out), the
  // rating last — the chart stack keeps this order.
  grind('Grind', short: 'Grind'),
  dose('Dose', unit: ' g', decimals: 1, short: 'Dose'),
  // Pour Over: the water poured — what you set there instead of a yield.
  water('Water', unit: ' g', short: 'Water'),
  yieldG('Yield', unit: ' g', decimals: 1, short: 'Yield'),
  temperature('Temperature', unit: ' °C', decimals: 1, short: 'Temp'),
  shotTime('Shot time', isSetting: false, unit: ' s'),
  // Pour Over: the brewed coffee in the server, weighed after the brewer
  // came off — a result there, while an espresso's yield is set.
  beverage('Yield', isSetting: false, unit: ' g'),
  ratio('Ratio', isSetting: false, decimals: 2),
  match('Rating', isSetting: false, target: (80, 100)),
  // No TDS reading is stored yet: the chart stays hidden until there is.
  ey('EY', isSetting: false, unit: ' %', decimals: 1, target: (18, 22));

  const DialInMetric(
    this.label, {
    this.isSetting = true,
    this.unit = '',
    this.decimals = 0,
    this.short,
    this.target,
  });

  final String label;
  final bool isSetting;
  final String unit;

  /// Most decimals shown; trailing zeros are dropped.
  final int decimals;

  /// The word in the change bar.
  final String? short;

  /// Target range, drawn as a band.
  final (double, double)? target;

  /// The name on [machine]: a pour over is brewed, not pulled.
  String labelOn(String machine) =>
      this == shotTime && machine == 'pourover' ? 'Brew time' : label;

  String format(double v, {bool withUnit = true}) {
    if (this == ratio) return '1:${_trim(v, 1)}';
    if (this == grind) return _trim(v, 2);
    return '${_trim(v, decimals)}${withUnit ? unit : ''}';
  }
}

String _trim(double v, int decimals) {
  var t = v.toStringAsFixed(decimals);
  if (t.contains('.')) {
    t = t.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
  return t == '-0' ? '0' : t;
}

/// 0 … 100 from the rating: the score of the drag rating, else stars × 20,
/// else null.
double? matchScore(Shot shot) {
  final score = shot.rateValues.score;
  if (score != null) return score.toDouble();
  final stars = shot.rating;
  if (stars != null && stars > 0) return stars * 20.0;
  return null;
}

/// Which profile a shot belongs to: the Meticulous profile ID (stays the
/// same after a rename), else the profile name. Shots brewed without a
/// profile share one entry per machine.
String dialInProfileKey(Shot shot) {
  if (shot.machine == 'meticulous') {
    final id = _profileMap(shot)?['id']?.toString();
    if (id != null && id.isNotEmpty) return 'meticulous:id:$id';
  }
  final name = shot.profileName?.trim();
  if (name == null || name.isEmpty) return '${shot.machine}:$_noProfile';
  return '${shot.machine}:name:${name.toLowerCase()}';
}

const _noProfile = 'none';

Map<String, dynamic>? _profileMap(Shot shot) {
  final raw = shot.profileJson;
  if (raw == null || raw.isEmpty) return null;
  try {
    final m = jsonDecode(raw);
    return m is Map ? Map<String, dynamic>.from(m) : null;
  } on FormatException {
    return null;
  }
}

/// One shot with the values the charts need.
class DialInShot {
  DialInShot._(this.shot, this.bag, this.values, this.targetYield);

  factory DialInShot.of(Shot shot, Bean? bag) {
    final pourOver = shot.machine == 'pourover';
    final target = shot.machine == 'meticulous'
        ? _positive(_profileMap(shot)?['final_weight'])
        : null;
    final dose = _positive(shot.doseGrams);
    // Pour Over: finalWeight is the water poured, the yield is what ended
    // up in the server; the ratio is water to coffee, as brewers count it.
    final water = pourOver ? _positive(shot.finalWeight) : null;
    final yieldG = pourOver ? null : target ?? _positive(shot.finalWeight);
    final out = water ?? yieldG;
    final grind = double.tryParse((shot.grindSize ?? '').trim());
    final ms = shot.durationMs;
    return DialInShot._(shot, bag, {
      DialInMetric.match: matchScore(shot),
      DialInMetric.grind: grind,
      DialInMetric.dose: dose,
      DialInMetric.water: water,
      DialInMetric.yieldG: yieldG,
      DialInMetric.beverage: pourOver ? _positive(shot.beverageGrams) : null,
      DialInMetric.ratio: dose != null && out != null ? out / dose : null,
      DialInMetric.temperature: _positive(shot.profileTemp),
      DialInMetric.shotTime: ms != null && ms > 0 ? ms / 1000 : null,
      DialInMetric.ey: null,
    }, target != null);
  }

  final Shot shot;

  /// Stars for the rating row: the shot's own (by hand or auto), else from
  /// the score (100 = 5); null without a rating.
  int? get stars {
    final own = shot.rating;
    if (own != null && own > 0) return own;
    final score = values[DialInMetric.match];
    if (score == null) return null;
    return (score / 20).round().clamp(1, 5);
  }

  final Bean? bag;
  final Map<DialInMetric, double?> values;

  /// Yield is the profile's target, not the weight in the cup.
  final bool targetYield;

  double? operator [](DialInMetric m) => values[m];

  DateTime get time => shot.timestamp;

  /// The calendar day (local time) the shot was made.
  DateTime get day {
    final t = shot.timestamp.toLocal();
    return DateTime(t.year, t.month, t.day);
  }

  /// Days since roasting on that day, null without a roast date.
  int? get roastAge {
    final roast = bag?.roastDate?.toLocal();
    if (roast == null) return null;
    return day.difference(DateTime(roast.year, roast.month, roast.day)).inDays;
  }
}

double? _positive(Object? v) {
  final d = v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);
  return d != null && d.isFinite && d > 0 ? d : null;
}

/// What was changed between two shots in a row.
sealed class DialInChange {
  const DialInChange();

  String get short;
}

class SettingChange extends DialInChange {
  const SettingChange(this.metric, this.from, this.to);

  final DialInMetric metric;
  final double from;
  final double to;

  @override
  String get short => metric.short!;

  /// "Temperature 93 → 94 °C".
  String get text =>
      '${metric.label} ${metric.format(from, withUnit: false)} → '
      '${metric.format(to)}';

  @override
  bool operator ==(Object other) =>
      other is SettingChange &&
      other.metric == metric &&
      other.from == from &&
      other.to == to;

  @override
  int get hashCode => Object.hash(metric, from, to);
}

class BagChange extends DialInChange {
  const BagChange();

  @override
  String get short => 'New bag';

  @override
  bool operator ==(Object other) => other is BagChange;

  @override
  int get hashCode => 1;
}

/// Changes from [prev] to [cur]; only settings both shots have count, and
/// small differences (measuring noise) don't.
List<DialInChange> diff(DialInShot prev, DialInShot cur) {
  final out = <DialInChange>[];
  for (final m in [
    DialInMetric.grind,
    DialInMetric.dose,
    DialInMetric.water,
    DialInMetric.yieldG,
    DialInMetric.temperature,
  ]) {
    final a = prev[m], b = cur[m];
    if (a == null || b == null) continue;
    final d = (b - a).abs();
    final min = switch (m) {
      DialInMetric.dose => 0.1,
      // Poured by hand: a few grams either way are no change.
      DialInMetric.water => 5.0,
      // A weighed yield wobbles; a target set in the profile does not.
      DialInMetric.yieldG => prev.targetYield && cur.targetYield ? 0.0 : 1.0,
      DialInMetric.temperature => 0.5,
      _ => 0.0,
    };
    final changed = min == 0 ? d > 1e-9 : d >= min - 1e-9;
    if (changed) out.add(SettingChange(m, a, b));
  }
  final pb = prev.shot.beanId, cb = cur.shot.beanId;
  if (pb != null && cb != null && pb != cb) out.add(const BagChange());
  return out;
}

/// The last three shots all reached a rating of 80.
bool isDialedIn(DialInSeries series) {
  final s = series.shots;
  if (s.length < 3) return false;
  return s
      .sublist(s.length - 3)
      .every((x) => (x[DialInMetric.match] ?? -1) >= 80);
}

/// Shots of one calendar day, by index into [DialInSeries.shots].
class DialInDay {
  const DialInDay(this.day, this.first, this.last, this.roastAge);

  final DateTime day;
  final int first;
  final int last;
  final int? roastAge;
}

class DialInSeries {
  DialInSeries._(this.profileKey, this.profileName, this.shots)
    : changes = [
        for (var i = 0; i < shots.length; i++)
          i == 0 ? const <DialInChange>[] : diff(shots[i - 1], shots[i]),
      ];

  /// [shots] of one coffee and profile, in any order; sorted by brew time.
  factory DialInSeries.of(
    String profileKey,
    Iterable<Shot> shots,
    Map<int, Bean> bags,
  ) {
    final sorted = shots.toList()
      ..sort((a, b) {
        final t = a.timestamp.compareTo(b.timestamp);
        return t != 0 ? t : a.id.compareTo(b.id);
      });
    final list = [for (final s in sorted) DialInShot.of(s, bags[s.beanId])];
    final name = sorted.reversed
        .map((s) => s.profileName?.trim())
        .firstWhere((n) => n != null && n.isNotEmpty, orElse: () => null);
    return DialInSeries._(
      profileKey,
      profileKey.endsWith(':$_noProfile') ? 'No profile' : name ?? 'Profile',
      list,
    );
  }

  final String profileKey;

  /// The name of the newest shot's profile; "No profile" for the shots
  /// brewed without one.
  final String profileName;

  /// Brewed without a profile (one such entry per machine).
  bool get noProfile => profileKey.endsWith(':$_noProfile');

  /// The machine key of the newest shot.
  String get machine => shots.last.shot.machine;
  final List<DialInShot> shots;

  /// Per shot, what changed against the one before (empty for the first).
  final List<List<DialInChange>> changes;

  DateTime? get lastShot => shots.isEmpty ? null : shots.last.time;

  /// The charts to draw: those at least one shot has a value for.
  List<DialInMetric> get metrics => [
    for (final m in DialInMetric.values)
      if (shots.any((s) => s[m] != null)) m,
  ];

  /// How many shots have a rating.
  int get ratedCount =>
      shots.where((s) => s[DialInMetric.match] != null).length;

  /// How often a setting was changed.
  int changeCount(DialInMetric m) => changes
      .where((c) => c.any((x) => x is SettingChange && x.metric == m))
      .length;

  List<DialInDay> get days {
    final out = <DialInDay>[];
    for (var i = 0; i < shots.length; i++) {
      final d = shots[i].day;
      if (out.isNotEmpty && out.last.day == d) {
        final l = out.last;
        out[out.length - 1] = DialInDay(l.day, l.first, i, l.roastAge);
      } else {
        out.add(DialInDay(d, i, i, shots[i].roastAge));
      }
    }
    return out;
  }
}

/// All dial-ins of one coffee, newest first. [bags]: the coffee's bags.
List<DialInSeries> dialInsOf(Iterable<Shot> shots, Iterable<Bean> bags) {
  final byId = {for (final b in bags) b.id: b};
  final groups = <String, List<Shot>>{};
  for (final s in shots) {
    // Every machine counts — Espresso, GaggiMate, Pour Over and any that
    // comes later.
    if (s.deletedAt != null) continue;
    if (!byId.containsKey(s.beanId)) continue;
    final key = dialInProfileKey(s);
    groups.putIfAbsent(key, () => []).add(s);
  }
  final out = [
    for (final e in groups.entries) DialInSeries.of(e.key, e.value, byId),
  ]..sort((a, b) => b.lastShot!.compareTo(a.lastShot!));
  return out;
}
