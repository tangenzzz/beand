import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../database/database.dart';
import '../../models/dial_in.dart';
import '../../models/machine_profile.dart';
import '../../services/brew_recipe_store.dart';
import '../../services/dial_in_source.dart';
import '../../services/profile_images.dart';
import '../../theme/app_theme.dart';
import '../history/history_logic.dart';
import '../history/shot_detail_screen.dart';

// Dial-in: per coffee and profile, which settings were changed from shot to
// shot and what that did. A stack of charts over the shots (one column each,
// in brew order) — settings in one field, results in another — and the
// chosen shot floating over the bottom of the page.

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _dayText(DateTime d) => '${d.day} ${_months[d.month - 1]}';

/// "9 Dec · +9 d", or the date alone without a roast date.
String dialInDayLabel(DateTime day, int? roastAge) =>
    roastAge == null ? _dayText(day) : '${_dayText(day)} · +$roastAge d';

/// The entry's name in the Dial-in head: the profile, or "No profile ·
/// Pour Over" for the shots of one machine brewed without a profile. (On
/// the coffee screen the row's machine badge says which, so it's just "No
/// profile" there.)
String dialInTitle(DialInSeries s) {
  if (!s.noProfile) return s.profileName;
  final known = ShotMachine.values.where((m) => m.key == s.machine);
  final machine = known.isEmpty ? s.machine : known.first.label;
  return '${s.profileName} · $machine';
}

class DialInScreen extends StatefulWidget {
  const DialInScreen({
    super.key,
    required this.coffeeKey,
    required this.profileKey,
    required this.coffeeName,
    this.shotId,
  });

  final String coffeeKey;
  final String profileKey;
  final String coffeeName;

  /// The shot chosen at the start; the newest without one.
  final int? shotId;

  @override
  State<DialInScreen> createState() => _DialInScreenState();
}

class _DialInScreenState extends State<DialInScreen> {
  late final Stream<List<DialInSeries>> _stream = watchDialIns(
    context.read<AppDatabase>(),
    widget.coffeeKey,
  );
  int? _selectedId;

  // The floating shot panel: folded to its first line, and how tall it is
  // (the list leaves that much room at its end, so nothing stays hidden).
  bool _folded = false;
  final _panelKey = GlobalKey();
  double _panelH = 160;

  @override
  void initState() {
    super.initState();
    _selectedId = widget.shotId;
  }

  void _measurePanel() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = _panelKey.currentContext?.findRenderObject() as RenderBox?;
      if (!mounted || box == null || !box.hasSize) return;
      final h = box.size.height;
      if ((h - _panelH).abs() > 0.5) setState(() => _panelH = h);
    });
  }

  // Header: the profile on the left, the newest bag photo on the right —
  // whichever exist. A profile without a photo shows its color, as its
  // tile does elsewhere in the app (user 2026-12-11).
  List<_HeroPart> _parts(DialInSeries series) {
    final last = series.shots.last.shot;
    final machine = last.machine;
    final name = last.profileName;
    final recipes = context.watch<BrewRecipeStore?>();
    final profilePath =
        last.profileImagePath ??
        context.watch<ProfileImages?>()?.pathFor(
          machine: machine,
          profileName: name,
        ) ??
        (machine == 'pourover' ? recipes?.photoForName(name)?.path : null);
    final bean = series.shots.reversed
        .map((s) => s.bag?.photoPath)
        .firstWhere((p) => p != null && p.isNotEmpty, orElse: () => null);
    File? file(String? p) =>
        p != null && p.isNotEmpty && File(p).existsSync() ? File(p) : null;
    final profileFile = file(profilePath);
    final profileFill = profileFile == null
        ? _profileColor(last, recipes)
        : null;
    final beanFile = file(bean);
    return [
      if (profileFile != null)
        _HeroPart.photo(profileFile)
      else if (profileFill != null)
        _HeroPart.color(profileFill),
      if (beanFile != null) _HeroPart.photo(beanFile),
    ];
  }

  /// Profile colors of the machines' profiles, by "machine:name" (null:
  /// none known); looked up once per screen.
  final _machineColors = <String, Color?>{};

  // The color the profile's tile has: a pour-over recipe's own or
  // placeholder color, a machine profile's accent color (else its
  // placeholder from the ID), as the shot stored it if the profile is gone.
  Color? _profileColor(Shot shot, BrewRecipeStore? recipes) {
    final name = shot.profileName?.trim();
    if (name == null || name.isEmpty) return null;
    if (shot.machine == 'pourover') {
      final r = recipes?.byName(name);
      return r == null ? null : profileColor(r.accentColor, r.id);
    }
    final key = '${shot.machine}:$name';
    if (_machineColors.containsKey(key)) {
      return _machineColors[key] ?? _storedHex(shot.profileColor);
    }
    _machineColors[key] = null;
    final db = context.read<AppDatabase>();
    db.storedProfileByName(name, machine: shot.machine).then((p) {
      if (p == null || !mounted) return;
      try {
        final json = jsonDecode(p.json);
        if (json is! Map) return;
        final profile = MachineProfile.fromJson(
          Map<String, dynamic>.from(json),
        );
        setState(() => _machineColors[key] = profile.accentColor);
      } on FormatException {
        // A broken copy: the shot's color, if any.
      }
    });
    return _storedHex(shot.profileColor);
  }

  static Color? _storedHex(String? hex) {
    final value = hex == null
        ? null
        : int.tryParse(hex.replaceFirst('#', ''), radix: 16);
    return value == null ? null : Color(0xFF000000 | value);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final safe = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      appBar: AppBar(titleSpacing: 0, title: const Text('Dial-in')),
      body: StreamBuilder<List<DialInSeries>>(
        stream: _stream,
        builder: (context, snap) {
          final all = snap.data;
          if (all == null) return const SizedBox.shrink();
          final series = all
              .where((s) => s.profileKey == widget.profileKey)
              .firstOrNull;
          if (series == null || series.shots.isEmpty) {
            return Center(
              child: Text(
                'No shots',
                style: TextStyle(color: colors.textSecondary),
              ),
            );
          }
          var sel = series.shots.indexWhere((s) => s.shot.id == _selectedId);
          if (sel < 0) sel = series.shots.length - 1;
          _measurePanel();
          final photos = _parts(series);
          return Stack(
            children: [
              ListView(
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.tileOuterMargin,
                  0,
                  AppSpacing.tileOuterMargin,
                  _panelH + 16 + safe,
                ),
                children: [
                  Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: colors.card,
                      borderRadius: BorderRadius.circular(AppRadii.tile),
                    ),
                    child: Stack(
                      children: [
                        if (photos.isNotEmpty)
                          Positioned(
                            left: 0,
                            right: 0,
                            top: 0,
                            height: _heroH,
                            child: _HeroBackground(photos: photos),
                          ),
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            8,
                            photos.isEmpty ? 16 : _heroTextTop,
                            12,
                            12,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: _Head(
                                  name: widget.coffeeName,
                                  series: series,
                                  onPhoto: photos.isNotEmpty,
                                ),
                              ),
                              const SizedBox(height: 14),
                              DialInChartStack(
                                series: series,
                                selected: sel,
                                onSelect: (i) => setState(
                                  () => _selectedId = series.shots[i].shot.id,
                                ),
                                // Rating happens in the shot; the chart
                                // updates by itself afterwards.
                                onRate: (i) {
                                  final id = series.shots[i].shot.id;
                                  setState(() => _selectedId = id);
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          ShotDetailScreen(shotId: id),
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              // The chosen shot floats over the bottom and stays while the
              // page scrolls; a swipe down or a tap on the handle folds it.
              Positioned(
                left: 6,
                right: 6,
                bottom: 12 + safe,
                child: KeyedSubtree(
                  key: _panelKey,
                  child: DialInShotCard(
                    series: series,
                    index: sel,
                    folded: _folded,
                    onFold: (f) => setState(() => _folded = f),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Height of the photo behind the head; it reaches into the change bar.
const _heroH = 230.0;

/// Where the head's text starts over a photo.
const _heroTextTop = 120.0;

/// Profile image and bag photo, sharp, the one on the left running softly
/// into the one on the right; fades into the tile at the bottom like
/// the photo on the coffee screen.
/// One side of the head: a photo, or a profile's plain color.
class _HeroPart {
  const _HeroPart.photo(File this.file) : color = null;
  const _HeroPart.color(Color this.color) : file = null;

  final File? file;
  final Color? color;
}

class _HeroBackground extends StatelessWidget {
  const _HeroBackground({required this.photos});

  final List<_HeroPart> photos;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget photo(_HeroPart p) => p.file == null
        ? ColoredBox(color: p.color!)
        : Image.file(
            p.file!,
            fit: BoxFit.cover,
            cacheWidth: 800,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          );
    Widget masked(_HeroPart f, {required bool left}) => ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (r) => LinearGradient(
        begin: left ? Alignment.centerLeft : Alignment.centerRight,
        end: left ? Alignment.centerRight : Alignment.centerLeft,
        stops: const [0.3, 0.72],
        colors: const [Colors.white, Colors.transparent],
      ).createShader(r),
      child: photo(f),
    );
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (photos.length == 1)
            photo(photos.single)
          else
            LayoutBuilder(
              // Each photo takes 70 % of the width; they overlap
              // in the middle where both fade.
              builder: (context, box) => Stack(
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: box.maxWidth * 0.7,
                    child: masked(photos[0], left: true),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    width: box.maxWidth * 0.7,
                    child: masked(photos[1], left: false),
                  ),
                ],
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, 0.5, 1],
                colors: [
                  colors.card.withValues(alpha: 0.15),
                  colors.card.withValues(alpha: 0.55),
                  colors.card,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Head extends StatelessWidget {
  const _Head({required this.name, required this.series, this.onPhoto = false});

  final String name;
  final DialInSeries series;

  /// Over a photo: a light shadow keeps the text readable.
  final bool onPhoto;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shadow = onPhoto
        ? const [Shadow(color: Colors.black54, blurRadius: 8)]
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          dialInTitle(series).toUpperCase(),
          style: TextStyle(
            color: colors.accent,
            fontSize: 11,
            letterSpacing: 0.6,
            shadows: shadow,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          name,
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 20,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
            shadows: shadow,
          ),
        ),
        const SizedBox(height: 3),
        DialInStatusText(series: series, style: const TextStyle(fontSize: 13)),
      ],
    );
  }
}

/// "8 shots · Dialed in" — the status in the accent color; "8 shots ·
/// 2 rated" while not every shot has a rating.
class DialInStatusText extends StatelessWidget {
  const DialInStatusText({super.key, required this.series, this.style});

  final DialInSeries series;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final n = series.shots.length;
    final rated = series.ratedCount;
    final base = (style ?? const TextStyle()).copyWith(
      color: colors.textSecondary,
    );
    return Text.rich(
      TextSpan(
        style: base,
        children: [
          TextSpan(text: n == 1 ? '1 shot' : '$n shots'),
          if (isDialedIn(series)) ...[
            const TextSpan(text: ' · '),
            TextSpan(
              text: 'Dialed in',
              style: TextStyle(color: colors.accent),
            ),
          ],
          // Not every shot rated yet: how many are.
          if (!isDialedIn(series) && rated > 0 && rated < n)
            TextSpan(text: ' · $rated rated'),
        ],
      ),
    );
  }
}

// ── Chart stack ──────────────────────────────────────────────────────────

/// Fixed part on the left: name and value of each chart, its y labels.
const _labelW = 104.0;
const _minCol = 36.0;
const _changeH = 24.0;
const _plotTop = 10.0;
const _xH = 22.0;

/// Room inside a field above the first and below the last chart.
const _panelPad = 4.0;

/// Space between the settings field and the results field.
const _panelGap = 14.0;

/// Plot height: Rating large, settings low, other results in between.
/// With few ratings the rating is a low row of numbers.
double _plotH(DialInMetric m, DialInSeries s) => m == DialInMetric.match
    ? (s.fewRatings ? 38 : 110)
    : m.isSetting
    ? 38
    : 48;
double _chartH(DialInMetric m, DialInSeries s) => _plotTop + _plotH(m, s) + 8;

/// Height of the "+" (rate this shot) in the rating chart: in the middle of
/// the row of numbers, or at the bottom under the curve.
double dialInRatePlusY(DialInSeries s) => s.fewRatings
    ? _plotTop + _plotH(DialInMetric.match, s) / 2
    : _plotTop + _plotH(DialInMetric.match, s) - 9;

/// The fields' color: a little darker than the tile.
Color _fieldColor(AppColors c) => Color.lerp(c.card, c.bg, 0.5)!;

/// Where the shots' columns and the charts lie: shared by every layer, so
/// all line up.
class DialInLayout {
  DialInLayout(this.series, double viewport)
    : col = math.max(
        _minCol,
        series.shots.isEmpty ? _minCol : viewport / series.shots.length,
      ),
      metrics = series.metrics,
      days = series.days {
    var y = _changeH;
    for (final group in [
      [
        for (final m in metrics)
          if (m.isSetting) m,
      ],
      [
        for (final m in metrics)
          if (!m.isSetting) m,
      ],
    ]) {
      if (group.isEmpty) continue;
      if (fields.isNotEmpty) y += _panelGap;
      final start = y;
      y += _panelPad;
      for (final m in group) {
        tops[m] = y;
        y += _chartH(m, series);
      }
      y += _panelPad;
      fields.add((start, y));
    }
    plotsBottom = y;
  }

  final DialInSeries series;
  final double col;
  final List<DialInMetric> metrics;
  final List<DialInDay> days;

  /// Top of each chart.
  final tops = <DialInMetric, double>{};

  /// The settings field and the results field, as top and bottom.
  final fields = <(double, double)>[];
  late final double plotsBottom;

  int get count => series.shots.length;
  double get width => col * count;
  double get height => plotsBottom + _xH;
  double x(int i) => col * (i + 0.5);
  double left(int i) => col * i;
  bool changed(int i) => series.changes[i].isNotEmpty;

  /// The column at [dx], clamped.
  int indexAt(double dx) => (dx / col).floor().clamp(0, count - 1);
}

/// Value range of a chart: min/max of the values with ~15 % room.
class DialInScale {
  factory DialInScale.of(DialInSeries series, DialInMetric m) {
    final vs = [
      for (final s in series.shots)
        if (s[m] != null) s[m]!,
    ];
    final lo = vs.reduce(math.min), hi = vs.reduce(math.max);
    var span = hi - lo;
    if (span < 1e-9) span = math.max(lo.abs() * 0.1, 1);
    return DialInScale._(
      lo,
      hi,
      lo - span * 0.15,
      hi + span * 0.15,
      _plotH(m, series),
    );
  }

  DialInScale._(this.dataLo, this.dataHi, this.lo, this.hi, this.height);

  final double dataLo, dataHi, lo, hi, height;

  double y(double v) => _plotTop + (1 - (v - lo) / (hi - lo)) * height;

  List<double> get grid =>
      (dataHi - dataLo).abs() < 1e-9 ? [dataLo] : [dataLo, dataHi];
}

class DialInChartStack extends StatefulWidget {
  const DialInChartStack({
    super.key,
    required this.series,
    required this.selected,
    required this.onSelect,
    this.onRate,
  });

  final DialInSeries series;
  final int selected;
  final ValueChanged<int> onSelect;

  /// A tap on the "+" of a shot without a rating.
  final ValueChanged<int>? onRate;

  @override
  State<DialInChartStack> createState() => _DialInChartStackState();
}

class _DialInChartStackState extends State<DialInChartStack> {
  final _scroll = ScrollController();
  int _shownCount = -1;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  // Starts at the end (the newest shots), and again when a shot is added.
  void _toEnd(int count) {
    if (count == _shownCount) return;
    _shownCount = count;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return LayoutBuilder(
      builder: (context, box) {
        final layout = DialInLayout(widget.series, box.maxWidth - _labelW);
        _toEnd(layout.count);
        final scales = {
          for (final m in layout.metrics) m: DialInScale.of(widget.series, m),
        };
        final sel = widget.selected;
        return SizedBox(
          height: layout.height,
          child: Stack(
            children: [
              // The two fields, over the full width (they don't scroll).
              Positioned.fill(
                child: CustomPaint(painter: _FieldPainter(layout, colors)),
              ),
              // Clipped at the labels, so nothing has to cover the shots
              // scrolling past (and the header photo can fade out behind).
              Padding(
                padding: const EdgeInsets.only(left: _labelW),
                child: ClipRect(
                  child: SingleChildScrollView(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    child: GestureDetector(
                      key: const ValueKey('dial-in-columns'),
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (d) {
                        final i = layout.indexAt(d.localPosition.dx);
                        final top = layout.tops[DialInMetric.match];
                        final plusY = top == null
                            ? null
                            : top + dialInRatePlusY(widget.series);
                        // The "+" takes a 44 pt high band of its column.
                        if (widget.onRate != null &&
                            plusY != null &&
                            widget.series.shots[i][DialInMetric.match] ==
                                null &&
                            (d.localPosition.dy - plusY).abs() <= 22) {
                          widget.onRate!(i);
                        } else {
                          widget.onSelect(i);
                        }
                      },
                      child: CustomPaint(
                        painter: _BackPainter(layout, colors),
                        foregroundPainter: _CursorPainter(layout, sel, colors),
                        child: SizedBox(
                          width: layout.width,
                          height: layout.height,
                          child: Stack(
                            children: [
                              CustomPaint(
                                size: Size(layout.width, _changeH),
                                painter: _HeadPainter(layout, colors),
                              ),
                              for (final m in layout.metrics)
                                Positioned(
                                  left: 0,
                                  top: layout.tops[m],
                                  child: CustomPaint(
                                    key: ValueKey('dial-in-chart-${m.name}'),
                                    size: Size(
                                      layout.width,
                                      _chartH(m, layout.series),
                                    ),
                                    painter: DialInChartPainter(
                                      layout: layout,
                                      metric: m,
                                      scale: scales[m]!,
                                      selected: sel,
                                      colors: colors,
                                    ),
                                  ),
                                ),
                              Positioned(
                                left: 0,
                                top: layout.plotsBottom,
                                child: CustomPaint(
                                  size: Size(layout.width, _xH),
                                  painter: _XPainter(layout, sel, colors),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // Names, values and y labels stay in place while the shots
              // scroll.
              IgnorePointer(
                child: SizedBox(
                  width: _labelW,
                  height: layout.height,
                  child: Stack(
                    children: [
                      for (final m in layout.metrics) ...[
                        Positioned(
                          left: 10,
                          width: _labelW - 42,
                          top: layout.tops[m],
                          height: _chartH(m, layout.series),
                          child: _Label(
                            metric: m,
                            label: m.labelOn(widget.series.machine),
                            value: widget.series.shots[sel][m],
                          ),
                        ),
                        // The row of ratings has no scale.
                        if (!(m == DialInMetric.match &&
                            widget.series.fewRatings))
                          for (final v in scales[m]!.grid)
                            Positioned(
                              right: 4,
                              width: 30,
                              top: layout.tops[m]! + scales[m]!.y(v) - 6,
                              child: Text(
                                m.format(v, withUnit: false),
                                textAlign: TextAlign.right,
                                maxLines: 1,
                                style: TextStyle(
                                  color: colors.textTertiary,
                                  fontSize: 9,
                                ),
                              ),
                            ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Name and the chosen shot's value of one chart, left of it.
class _Label extends StatelessWidget {
  const _Label({
    required this.metric,
    required this.label,
    required this.value,
  });

  final DialInMetric metric;
  final String label;
  final double? value;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: colors.textSecondary, fontSize: 10.5),
        ),
        const SizedBox(height: 1),
        Text(
          value == null ? '–' : metric.format(value!),
          key: ValueKey('dial-in-value-${metric.name}'),
          maxLines: 1,
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 14,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

// The settings field and the results field: a little darker than the tile,
// over the full width (behind the labels too).
class _FieldPainter extends CustomPainter {
  _FieldPainter(this.layout, this.colors);

  final DialInLayout layout;
  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final field = Paint()..color = _fieldColor(colors);
    for (final (top, bottom) in layout.fields) {
      canvas.drawRRect(
        RRect.fromLTRBR(0, top, size.width, bottom, const Radius.circular(12)),
        field,
      );
    }
  }

  @override
  bool shouldRepaint(_FieldPainter old) =>
      old.layout != layout || old.colors != colors;
}

// Days split by thin lines; the columns where something was changed get a
// light tint that fades out downwards.
class _BackPainter extends CustomPainter {
  _BackPainter(this.layout, this.colors);

  final DialInLayout layout;
  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final bottom = layout.plotsBottom;
    final fade = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          colors.textPrimary.withValues(alpha: 0.10),
          colors.textPrimary.withValues(alpha: 0),
        ],
        stops: const [0, 0.75],
      ).createShader(Rect.fromLTRB(0, 0, size.width, bottom));
    for (var i = 0; i < layout.count; i++) {
      if (!layout.changed(i)) continue;
      canvas.drawRRect(
        RRect.fromLTRBR(
          layout.left(i) + 2,
          0,
          layout.left(i + 1) - 2,
          bottom,
          const Radius.circular(6),
        ),
        fade,
      );
    }
    final line = Paint()
      ..color = colors.divider
      ..strokeWidth = 0.5;
    for (final d in layout.days.skip(1)) {
      final x = layout.left(d.first);
      canvas.drawLine(Offset(x, 0), Offset(x, bottom), line);
    }
  }

  @override
  bool shouldRepaint(_BackPainter old) =>
      old.layout != layout || old.colors != colors;
}

class _CursorPainter extends CustomPainter {
  _CursorPainter(this.layout, this.selected, this.colors);

  final DialInLayout layout;
  final int selected;
  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final x = layout.x(selected);
    canvas.drawLine(
      Offset(x, _changeH),
      Offset(x, layout.plotsBottom),
      Paint()
        ..color = colors.textPrimary.withValues(alpha: 0.45)
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_CursorPainter old) =>
      old.selected != selected || old.layout != layout;
}

TextPainter _text(String s, TextStyle style, {double? maxWidth}) => TextPainter(
  text: TextSpan(text: s, style: style),
  textDirection: TextDirection.ltr,
  maxLines: 1,
  ellipsis: maxWidth == null ? null : '…',
)..layout(maxWidth: maxWidth ?? double.infinity);

// Change bar: per shot what was changed ("2×" in the warning color for
// more than one). No dates: the days are told apart by the lines.
class _HeadPainter extends CustomPainter {
  _HeadPainter(this.layout, this.colors);

  final DialInLayout layout;
  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < layout.count; i++) {
      final c = layout.series.changes[i];
      if (c.isEmpty) continue;
      final many = c.length > 1;
      final tp = _text(
        many ? '${c.length}×' : c.single.short,
        TextStyle(
          color: many ? colors.sensorUp : colors.textSecondary,
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
        ),
        maxWidth: layout.col - 2,
      );
      tp.paint(
        canvas,
        Offset(layout.x(i) - tp.width / 2, (_changeH - tp.height) / 2),
      );
    }
  }

  @override
  bool shouldRepaint(_HeadPainter old) =>
      old.layout != layout || old.colors != colors;
}

class _XPainter extends CustomPainter {
  _XPainter(this.layout, this.selected, this.colors);

  final DialInLayout layout;
  final int selected;
  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < layout.count; i++) {
      final tp = _text(
        '${i + 1}',
        TextStyle(
          color: i == selected ? colors.textPrimary : colors.textTertiary,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
        ),
      );
      tp.paint(canvas, Offset(layout.x(i) - tp.width / 2, 6));
    }
  }

  @override
  bool shouldRepaint(_XPainter old) =>
      old.selected != selected || old.layout != layout;
}

/// One chart: settings as a grey step line (the value holds until the next
/// change), results as a white line; a missing value leaves a gap. Points
/// only where something was changed (a ring) and at the chosen shot.
class DialInChartPainter extends CustomPainter {
  DialInChartPainter({
    required this.layout,
    required this.metric,
    required this.scale,
    required this.selected,
    required this.colors,
  });

  final DialInLayout layout;
  final DialInMetric metric;
  final DialInScale scale;
  final int selected;
  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final shots = layout.series.shots;
    final w = layout.width;
    if (metric == DialInMetric.match && layout.series.fewRatings) {
      _paintFewRatings(canvas);
      return;
    }
    final target = metric.target;
    if (target != null) {
      final top = scale.y(math.min(target.$2, scale.hi));
      final bottom = scale.y(math.max(target.$1, scale.lo));
      if (bottom > top) {
        canvas.drawRect(
          Rect.fromLTRB(0, top, w, bottom),
          Paint()..color = colors.accent.withValues(alpha: 0.14),
        );
      }
    }
    // Dotted grid lines.
    final dot = Paint()
      ..color = colors.divider
      ..strokeWidth = 1;
    for (final v in scale.grid) {
      final y = scale.y(v);
      for (var x = 0.0; x < w; x += 3) {
        canvas.drawLine(Offset(x, y), Offset(x + 1, y), dot);
      }
    }
    if (metric == DialInMetric.match) {
      _paintRatingCurve(canvas);
      return;
    }

    final setting = metric.isSetting;
    final color = setting ? colors.textSecondary : colors.textPrimary;
    final path = Path();
    double? prev;
    for (var i = 0; i < shots.length; i++) {
      final v = shots[i][metric];
      final x = layout.x(i);
      if (v == null) {
        // A step holds until the column ends; then the gap.
        if (setting && prev != null) path.lineTo(layout.left(i), scale.y(prev));
        prev = null;
        continue;
      }
      if (prev == null) {
        path.moveTo(setting ? layout.left(i) : x, scale.y(v));
        if (setting) path.lineTo(x, scale.y(v));
      } else if (setting) {
        path
          ..lineTo(x, scale.y(prev))
          ..lineTo(x, scale.y(v));
      } else {
        path.lineTo(x, scale.y(v));
      }
      prev = v;
    }
    if (setting && prev != null) path.lineTo(w, scale.y(prev));
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = setting ? 1.5 : 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );

    final field = _fieldColor(colors);
    for (var i = 0; i < shots.length; i++) {
      final v = shots[i][metric];
      if (v == null) continue;
      final c = Offset(layout.x(i), scale.y(v));
      final changed =
          setting &&
          layout.series.changes[i].any(
            (x) => x is SettingChange && x.metric == metric,
          );
      if (changed) {
        canvas
          ..drawCircle(c, 4.5, Paint()..color = field)
          ..drawCircle(
            c,
            4.5,
            Paint()
              ..color = colors.sensorUp
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2,
          );
      } else if (i == selected) {
        canvas.drawCircle(c, 4.5, Paint()..color = colors.textPrimary);
      }
    }
  }

  // Few ratings: each rating as a number in its column, a "+" to rate the
  // others.
  void _paintFewRatings(Canvas canvas) {
    final shots = layout.series.shots;
    final cy = dialInRatePlusY(layout.series);
    for (var i = 0; i < shots.length; i++) {
      final v = shots[i][metric];
      final x = layout.x(i);
      if (v == null) {
        _plus(canvas, Offset(x, cy), 11);
        continue;
      }
      final sel = i == selected;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(x, cy), width: 30, height: 22),
          const Radius.circular(11),
        ),
        Paint()
          ..color = sel
              ? colors.textPrimary
              : colors.textPrimary.withValues(alpha: 0.08),
      );
      final tp = _text(
        '${v.round()}',
        TextStyle(
          color: sel
              ? colors.card
              : v >= metric.target!.$1
              ? colors.accent
              : colors.textPrimary,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
      tp.paint(canvas, Offset(x - tp.width / 2, cy - tp.height / 2));
    }
  }

  // Enough ratings: a curve through the rated shots — dashed and paler
  // across shots without a rating, which get a small "+" at the bottom.
  void _paintRatingCurve(Canvas canvas) {
    final shots = layout.series.shots;
    final pts = [
      for (var i = 0; i < shots.length; i++)
        if (shots[i][metric] != null)
          (i, Offset(layout.x(i), scale.y(shots[i][metric]!))),
    ];
    final solid = Paint()
      ..color = colors.textPrimary
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final faint = Paint()
      ..color = colors.textPrimary.withValues(alpha: 0.6)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var k = 1; k < pts.length; k++) {
      final (i0, a) = pts[k - 1];
      final (i1, b) = pts[k];
      if (i1 == i0 + 1) {
        canvas.drawLine(a, b, solid);
      } else {
        final d = b - a;
        final len = d.distance;
        final u = d / len;
        for (var t = 0.0; t < len; t += 7) {
          canvas.drawLine(a + u * t, a + u * math.min(t + 3, len), faint);
        }
      }
    }
    for (final (i, p) in pts) {
      canvas.drawCircle(
        p,
        i == selected ? 4.5 : 3,
        Paint()..color = colors.textPrimary,
      );
    }
    final py = dialInRatePlusY(layout.series);
    for (var i = 0; i < shots.length; i++) {
      if (shots[i][metric] == null) _plus(canvas, Offset(layout.x(i), py), 9);
    }
  }

  // A dashed circle with a "+": rate this shot.
  void _plus(Canvas canvas, Offset c, double r) {
    final p = Paint()
      ..color = colors.textTertiary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    const n = 12;
    for (var k = 0; k < n; k++) {
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        k * 2 * math.pi / n,
        math.pi / n,
        false,
        p,
      );
    }
    final h = r * 0.45;
    canvas
      ..drawLine(c - Offset(h, 0), c + Offset(h, 0), p..strokeWidth = 1.3)
      ..drawLine(c - Offset(0, h), c + Offset(0, h), p);
  }

  @override
  bool shouldRepaint(DialInChartPainter old) =>
      old.selected != selected || old.layout != layout || old.colors != colors;
}

// ── The chosen shot ──────────────────────────────────────────────────────

/// What the chosen shot changed and what that did — floating over the
/// bottom of the page. A swipe down or a tap on the handle folds it to its
/// first line, a swipe up or a tap opens it again.
class DialInShotCard extends StatelessWidget {
  const DialInShotCard({
    super.key,
    required this.series,
    required this.index,
    this.folded = false,
    this.onFold,
  });

  final DialInSeries series;
  final int index;
  final bool folded;
  final ValueChanged<bool>? onFold;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final s = series.shots[index];
    final changes = series.changes[index];
    final prev = index > 0 ? series.shots[index - 1] : null;
    final match = s[DialInMetric.match];
    final sub = [
      dialInDayLabel(s.day, s.roastAge),
      if (match != null) 'Rating ${match.round()}',
    ].join(' · ');
    final effect = prev == null ? null : dialInEffect(prev, s);
    final note = prev == null
        ? null
        : changes.length > 1
        ? "Several settings changed at once, their effects can't be "
              'separated.'
        : changes.isEmpty
        ? 'Same settings repeated: the difference shows your shot-to-shot '
              'variation.'
        : null;
    final body = TextStyle(color: colors.textSecondary, fontSize: 13);
    final warn = body.copyWith(color: colors.sensorUp, height: 1.35);
    return GestureDetector(
      onVerticalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v > 150 && !folded) onFold?.call(true);
        if (v < -150 && folded) onFold?.call(false);
      },
      // Glass: the tile color, see-through, the charts blurred behind it —
      // no border, no shadow, so it sits in the page instead of on it.
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: Container(
            key: const ValueKey('dial-in-shot-panel'),
            color: colors.card.withValues(alpha: 0.72),
            child: AnimatedSize(
              duration: const Duration(milliseconds: 180),
              alignment: Alignment.bottomCenter,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Handle: tap to fold or open.
                  Semantics(
                    button: true,
                    label: folded ? 'Show shot details' : 'Hide shot details',
                    child: InkWell(
                      key: const ValueKey('dial-in-shot-handle'),
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(18),
                      ),
                      onTap: () => onFold?.call(!folded),
                      child: SizedBox(
                        height: 16,
                        child: Center(
                          child: Container(
                            width: 32,
                            height: 4,
                            decoration: BoxDecoration(
                              color: colors.textTertiary.withValues(alpha: 0.6),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(14, 0, 4, folded ? 4 : 0),
                    child: Row(
                      children: [
                        Text(
                          '${series.machine == 'pourover' ? 'Brew' : 'Shot'} '
                          '${index + 1}',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: colors.textTertiary,
                              fontSize: 11,
                            ),
                          ),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: colors.accent,
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.only(left: 10, right: 6),
                          ),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  ShotDetailScreen(shotId: s.shot.id),
                            ),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('Open shot'),
                              Icon(Icons.chevron_right, size: 18),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!folded)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (prev == null)
                            Text('Starting point', style: body)
                          else if (changes.isEmpty)
                            Text('No changes', style: body)
                          else
                            Wrap(
                              children: [
                                for (final (i, c) in changes.indexed) ...[
                                  if (i > 0) Text(' · ', style: warn),
                                  Text(switch (c) {
                                    SettingChange() => c.text,
                                    BagChange() => 'New bag',
                                  }, style: warn),
                                ],
                              ],
                            ),
                          if (effect != null && effect.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              effect,
                              key: const ValueKey('dial-in-effect'),
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontSize: 13,
                              ),
                            ),
                          ],
                          if (note != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              note,
                              style: body.copyWith(fontSize: 12, height: 1.4),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Rating −3 · Shot time −1 s · EY +0.8 %": the results against the shot
/// before, only those both shots have.
String dialInEffect(DialInShot prev, DialInShot cur) {
  final parts = <String>[];
  for (final m in [
    DialInMetric.match,
    DialInMetric.shotTime,
    DialInMetric.beverage,
    DialInMetric.ey,
  ]) {
    final a = prev[m], b = cur[m];
    if (a == null || b == null) continue;
    final d = b - a;
    final text = m.format(d.abs());
    final sign = d.abs() < 1e-9 ? '±' : (d > 0 ? '+' : '−');
    parts.add('${m.labelOn(cur.shot.machine)} $sign$text');
  }
  return parts.join(' · ');
}
