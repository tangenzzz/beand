import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../database/database.dart';
import '../../models/dial_in.dart';
import '../../services/dial_in_source.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_button.dart';
import '../history/shot_detail_screen.dart';

// Dial-in: per coffee and profile, which settings were changed from shot to
// shot and what that did. A stack of charts over the shots (one column each,
// in brew order), and a card for the chosen shot.

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _dayText(DateTime d) => '${d.day} ${_months[d.month - 1]}';

/// "9 Dec · +9 d", or the date alone without a roast date.
String dialInDayLabel(DateTime day, int? roastAge) =>
    roastAge == null ? _dayText(day) : '${_dayText(day)} · +$roastAge d';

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

  @override
  void initState() {
    super.initState();
    _selectedId = widget.shotId;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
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
          return ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.tileOuterMargin,
              0,
              AppSpacing.tileOuterMargin,
              AppSpacing.tileOuterMargin * 3,
            ),
            children: [
              // One tile for everything: head, charts and the chosen shot.
              _Card(
                padding: const EdgeInsets.fromLTRB(8, 16, 12, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: _Head(name: widget.coffeeName, series: series),
                    ),
                    const SizedBox(height: 16),
                    DialInChartStack(
                      series: series,
                      selected: sel,
                      onSelect: (i) =>
                          setState(() => _selectedId = series.shots[i].shot.id),
                    ),
                    const SizedBox(height: 12),
                    Divider(
                      height: 1,
                      indent: 8,
                      endIndent: 4,
                      color: context.colors.divider,
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 16, 4, 0),
                      child: DialInShotCard(series: series, index: sel),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding});

  final Widget child;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding ?? const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: context.colors.card,
      borderRadius: BorderRadius.circular(AppRadii.tile),
    ),
    child: child,
  );
}

class _Head extends StatelessWidget {
  const _Head({required this.name, required this.series});

  final String name;
  final DialInSeries series;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$name · ${series.profileName}',
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        DialInStatusText(series: series, style: const TextStyle(fontSize: 13)),
      ],
    );
  }
}

/// "8 shots · Dialed in" — the status in the accent color.
class DialInStatusText extends StatelessWidget {
  const DialInStatusText({super.key, required this.series, this.style});

  final DialInSeries series;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final n = series.shots.length;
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
        ],
      ),
    );
  }
}

// ── Chart stack ──────────────────────────────────────────────────────────

/// Width of the fixed y labels on the left.
const _labelW = 36.0;
const _minCol = 36.0;
const _dateH = 18.0;
const _changeH = 24.0;
const _headH = _dateH + _changeH;
const _titleH = 24.0;
const _plotTop = 8.0;
const _xH = 20.0;

/// Line between the settings and the results.
const _splitH = 21.0;

/// Plot height: Match large, settings low, other results in between.
double _plotH(DialInMetric m) => m == DialInMetric.match
    ? 110
    : m.isSetting
    ? 38
    : 48;
double _chartH(DialInMetric m) => _plotTop + _plotH(m) + 8;

/// Where the shots' columns lie: shared by every chart, so all line up.
class DialInLayout {
  DialInLayout(this.series, double viewport)
    : col = math.max(
        _minCol,
        series.shots.isEmpty ? _minCol : viewport / series.shots.length,
      ),
      metrics = series.metrics,
      days = series.days;

  final DialInSeries series;
  final double col;
  final List<DialInMetric> metrics;
  final List<DialInDay> days;

  int get count => series.shots.length;
  double get width => col * count;

  /// The first result after a setting: the line goes above it.
  int? get split {
    final i = metrics.indexWhere((m) => !m.isSetting);
    return i > 0 ? i : null;
  }

  double get height =>
      _headH +
      metrics.fold(0.0, (h, m) => h + _titleH + _chartH(m)) +
      (split == null ? 0 : _splitH) +
      _xH;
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
    return DialInScale._(lo, hi, lo - span * 0.15, hi + span * 0.15, _plotH(m));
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
  });

  final DialInSeries series;
  final int selected;
  final ValueChanged<int> onSelect;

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
              SingleChildScrollView(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.only(left: _labelW),
                child: GestureDetector(
                  key: const ValueKey('dial-in-columns'),
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) =>
                      widget.onSelect(layout.indexAt(d.localPosition.dx)),
                  child: CustomPaint(
                    painter: _BackPainter(layout, colors),
                    foregroundPainter: _CursorPainter(layout, sel, colors),
                    child: SizedBox(
                      width: layout.width,
                      child: Column(
                        children: [
                          CustomPaint(
                            size: Size(layout.width, _headH),
                            painter: _HeadPainter(layout, colors),
                          ),
                          for (final (i, m) in layout.metrics.indexed) ...[
                            if (i == layout.split)
                              const SizedBox(height: _splitH),
                            const SizedBox(height: _titleH),
                            CustomPaint(
                              key: ValueKey('dial-in-chart-${m.name}'),
                              size: Size(layout.width, _chartH(m)),
                              painter: DialInChartPainter(
                                layout: layout,
                                metric: m,
                                scale: scales[m]!,
                                selected: sel,
                                colors: colors,
                              ),
                            ),
                          ],
                          CustomPaint(
                            size: Size(layout.width, _xH),
                            painter: _XPainter(layout, sel, colors),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // Titles and y labels stay in place while the shots scroll.
              IgnorePointer(
                child: Column(
                  children: [
                    _strip(colors, _headH),
                    for (final (i, m) in layout.metrics.indexed) ...[
                      if (i == layout.split)
                        SizedBox(
                          height: _splitH,
                          child: Center(
                            child: Divider(
                              key: const ValueKey('dial-in-split'),
                              height: 1,
                              color: colors.divider,
                            ),
                          ),
                        ),
                      SizedBox(
                        height: _titleH,
                        child: _Title(
                          metric: m,
                          series: widget.series,
                          selected: sel,
                        ),
                      ),
                      _yLabels(colors, scales[m]!, m),
                    ],
                    _strip(colors, _xH),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _strip(AppColors colors, double h) => Align(
    alignment: Alignment.centerLeft,
    child: Container(width: _labelW, height: h, color: colors.card),
  );

  Widget _yLabels(AppColors colors, DialInScale scale, DialInMetric m) => Align(
    alignment: Alignment.centerLeft,
    child: Container(
      width: _labelW,
      height: _chartH(m),
      color: colors.card,
      child: Stack(
        children: [
          for (final v in scale.grid)
            Positioned(
              left: 0,
              right: 5,
              top: scale.y(v) - 7,
              child: Text(
                m.format(v, withUnit: false),
                textAlign: TextAlign.right,
                maxLines: 1,
                style: TextStyle(color: colors.textTertiary, fontSize: 9.5),
              ),
            ),
        ],
      ),
    ),
  );
}

class _Title extends StatelessWidget {
  const _Title({
    required this.metric,
    required this.series,
    required this.selected,
  });

  final DialInMetric metric;
  final DialInSeries series;
  final int selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final v = series.shots[selected][metric];
    final n = metric.isSetting ? series.changeCount(metric) : 0;
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            metric.label,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (metric.isSetting) ...[
            const SizedBox(width: 8),
            Text(
              'changed $n×',
              style: TextStyle(color: colors.textTertiary, fontSize: 11),
            ),
          ],
          const Spacer(),
          Text(
            v == null ? '–' : metric.format(v),
            key: ValueKey('dial-in-value-${metric.name}'),
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 12,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

// Days split by thin lines; the columns where something was changed get a
// light tint — over the whole height.
class _BackPainter extends CustomPainter {
  _BackPainter(this.layout, this.colors);

  final DialInLayout layout;
  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final bottom = size.height - _xH;
    final tint = Paint()..color = colors.textPrimary.withValues(alpha: 0.06);
    for (var i = 0; i < layout.count; i++) {
      if (!layout.changed(i)) continue;
      canvas.drawRRect(
        RRect.fromLTRBR(
          layout.left(i) + 2,
          _dateH,
          layout.left(i + 1) - 2,
          bottom,
          const Radius.circular(6),
        ),
        tint,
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
      Offset(x, _headH),
      Offset(x, size.height - _xH),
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

// Date bar (per day: date and roast age) and change bar (per shot: what
// was changed; "2×" in the warning color for more than one).
class _HeadPainter extends CustomPainter {
  _HeadPainter(this.layout, this.colors);

  final DialInLayout layout;
  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final style = TextStyle(color: colors.textSecondary, fontSize: 10);
    for (final d in layout.days) {
      final l = layout.left(d.first), r = layout.left(d.last + 1);
      final w = r - l - 4;
      var tp = _text(dialInDayLabel(d.day, d.roastAge), style);
      if (tp.width > w) tp = _text(_dayText(d.day), style, maxWidth: w);
      tp.paint(canvas, Offset(l + (r - l - tp.width) / 2, 1));
    }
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
        Offset(layout.x(i) - tp.width / 2, _dateH + (_changeH - tp.height) / 2),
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
      tp.paint(canvas, Offset(layout.x(i) - tp.width / 2, 4));
    }
  }

  @override
  bool shouldRepaint(_XPainter old) =>
      old.selected != selected || old.layout != layout;
}

/// One chart: settings as a step line in the secondary color (the value
/// holds until the next change), results as a white line with dots;
/// a missing value leaves a gap.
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
    final grid = Paint()
      ..color = colors.divider
      ..strokeWidth = 0.5;
    for (final v in scale.grid) {
      canvas.drawLine(Offset(0, scale.y(v)), Offset(w, scale.y(v)), grid);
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
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );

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
          ..drawCircle(c, 4.5, Paint()..color = colors.card)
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
      } else {
        canvas.drawCircle(c, 3, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(DialInChartPainter old) =>
      old.selected != selected || old.layout != layout || old.colors != colors;
}

// ── Detail card ──────────────────────────────────────────────────────────

/// What the chosen shot changed and what that did.
class DialInShotCard extends StatelessWidget {
  const DialInShotCard({super.key, required this.series, required this.index});

  final DialInSeries series;
  final int index;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final s = series.shots[index];
    final changes = series.changes[index];
    final prev = index > 0 ? series.shots[index - 1] : null;
    final match = s[DialInMetric.match];
    final sub = [
      dialInDayLabel(s.day, s.roastAge),
      if (match != null) 'Match ${match.round()}',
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              'Shot ${index + 1}',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            Text(
              sub,
              style: TextStyle(color: colors.textTertiary, fontSize: 11),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (prev == null)
          Text('Starting point', style: body)
        else if (changes.isEmpty)
          Text('No changes', style: body)
        else
          for (final c in changes)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(switch (c) {
                SettingChange() => c.text,
                BagChange() => 'New bag',
              }, style: body.copyWith(color: colors.sensorUp)),
            ),
        if (effect != null && effect.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            effect,
            key: const ValueKey('dial-in-effect'),
            style: TextStyle(color: colors.textPrimary, fontSize: 13),
          ),
        ],
        if (note != null) ...[
          const SizedBox(height: 8),
          Text(note, style: body.copyWith(fontSize: 12.5, height: 1.4)),
        ],
        const SizedBox(height: 14),
        AppButton(
          label: 'Open shot',
          variant: AppButtonVariant.neutral,
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ShotDetailScreen(shotId: s.shot.id),
            ),
          ),
        ),
      ],
    );
  }
}

/// "Match −3 · Shot time −1 s · EY +0.8 %": the results against the shot
/// before, only those both shots have.
String dialInEffect(DialInShot prev, DialInShot cur) {
  final parts = <String>[];
  for (final m in [
    DialInMetric.match,
    DialInMetric.shotTime,
    DialInMetric.ey,
  ]) {
    final a = prev[m], b = cur[m];
    if (a == null || b == null) continue;
    final d = b - a;
    final text = m.format(d.abs());
    final sign = d.abs() < 1e-9 ? '±' : (d > 0 ? '+' : '−');
    parts.add('${m.label} $sign$text');
  }
  return parts.join(' · ');
}
