import 'dart:math' as math;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../database/database.dart';
import '../../services/app_settings.dart';
import '../../theme/app_theme.dart';
import 'bean_stock.dart';
import 'freshness.dart';

class BeanGroup {
  BeanGroup(this.roaster, this.beans);

  // null = beans without a roaster, listed last.
  final String? roaster;
  final List<Bean> beans;
}

int _compareText(String a, String b) =>
    a.toLowerCase().compareTo(b.toLowerCase());

String? _clean(String? s) {
  final t = s?.trim();
  return (t == null || t.isEmpty) ? null : t;
}

// Grouped by roaster (A–Z, case-insensitive), then by name (A–Z). Roasters
// that differ only in spelling end up in one group.
List<BeanGroup> groupBeansByRoaster(Iterable<Bean> beans) {
  final byKey = <String, BeanGroup>{};
  final noRoaster = <Bean>[];
  for (final bean in beans) {
    final roaster = _clean(bean.roaster);
    if (roaster == null) {
      noRoaster.add(bean);
      continue;
    }
    byKey
        .putIfAbsent(roaster.toLowerCase(), () => BeanGroup(roaster, []))
        .beans
        .add(bean);
  }
  final groups = byKey.values.toList()
    ..sort((a, b) => _compareText(a.roaster!, b.roaster!));
  if (noRoaster.isNotEmpty) groups.add(BeanGroup(null, noRoaster));
  for (final g in groups) {
    g.beans.sort((a, b) => _compareText(a.name, b.name));
  }
  return groups;
}

/// Bags empty for longer than this are only found via the picker's search.
const beanPickerEmptyHidden = Duration(days: 30);

/// Bean picker of the shot/brew detail: open bags first, then sealed and
/// frozen ones, then emptied ones — each part grouped by roaster. Bags empty
/// for longer than [beanPickerEmptyHidden] are [searchOnly], except the
/// [selectedId] one.
List<({Bean bean, bool searchOnly})> beanPickerOrder(
  Iterable<Bean> beans, {
  int? selectedId,
  DateTime? now,
}) {
  final cutoff = (now ?? DateTime.now()).subtract(beanPickerEmptyHidden);
  final open = <Bean>[], rest = <Bean>[], emptied = <Bean>[], old = <Bean>[];
  for (final b in beans) {
    final empty = b.emptiedAt;
    if (empty == null) {
      (b.openedAt != null && !b.isFrozen ? open : rest).add(b);
    } else if (empty.isBefore(cutoff) && b.id != selectedId) {
      old.add(b);
    } else {
      emptied.add(b);
    }
  }
  return [
    for (final part in [open, rest, emptied, old])
      for (final g in groupBeansByRoaster(part))
        for (final b in g.beans) (bean: b, searchOnly: identical(part, old)),
  ];
}

// What the bean was roasted for — the lowercase value is stored
// (Beans.roastedFor), the label is displayed.
const roastedForOptions = [
  (value: 'filter', label: 'Filter'),
  (value: 'espresso', label: 'Espresso'),
  (value: 'omni', label: 'Omni'),
];

// How dark it is roasted — stored lowercase (Beans.roastLevel).
const roastLevelOptions = [
  (value: 'ultra-light', label: 'Ultra light'),
  (value: 'light', label: 'Light'),
  (value: 'medium', label: 'Medium'),
  (value: 'dark', label: 'Dark'),
];

String? roastLevelLabel(String? value) {
  for (final option in roastLevelOptions) {
    if (option.value == value) return option.label;
  }
  return null;
}

String? roastedForLabel(String? value) {
  for (final option in roastedForOptions) {
    if (option.value == value) return option.label;
  }
  return null;
}

// "Kenya · Washed" (without type and without "Roasted for" — both are
// deliberately left out of the list; empty if both are missing).
String beanSubtitle(Bean bean) => [
  _clean(bean.country),
  _clean(bean.processing),
].whereType<String>().join(' · ');

// Calendar days from [from] to [now] (never negative). Counted on UTC
// dates: local midnights are 23 or 25 hours apart around a clock change,
// and inDays would then lose a day in spring.
int calendarDaysSince(DateTime from, [DateTime? now]) {
  final today = now ?? DateTime.now();
  final days = DateTime.utc(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
  return days < 0 ? 0 : days;
}

// Days since the roast date (by calendar day), null without a roast date.
int? daysSinceRoast(Bean bean, [DateTime? now]) {
  final roast = bean.roastDate;
  return roast == null ? null : calendarDaysSince(roast, now);
}

// Days for the freshness ring: since roast, without the days in the freezer.
// Thawed without a roast date or without a known freeze date (from before it
// was recorded): since thawing. null without a start date. (Frozen beans show
// the ice ring instead, see BeanRow.)
int? daysSinceFreshnessStart(Bean bean, [DateTime? now]) {
  final roast = bean.roastDate;
  final thawed = bean.thawedDate;
  if (thawed != null && (roast == null || bean.frozenDate == null)) {
    return calendarDaysSince(thawed, now);
  }
  if (roast == null) return null;
  return math.max(0, calendarDaysSince(roast, now) - bean.frozenDays);
}

// Days off roast when a shot was made at [at], counted like the freshness
// ring (daysSinceFreshnessStart): freezer days don't count. Of the last stay
// in the freezer only the part before [at] is taken off; earlier stays (only
// their sum is known) count as before it. null without a roast date.
int? daysOffRoastAt(Bean bean, DateTime at) {
  final roast = bean.roastDate;
  if (roast == null) return null;
  final raw = calendarDaysSince(roast, at);
  final frozen = bean.frozenDate;
  final thawed = bean.thawedDate;
  if (frozen == null) {
    // Thawed before freeze dates were recorded: the ring counts from the
    // thaw date, so does the shot made after it.
    if (thawed != null) {
      return at.isBefore(thawed) ? raw : calendarDaysSince(thawed, at);
    }
    return math.max(0, raw - bean.frozenDays);
  }
  // Still frozen: [frozenDays] holds only the earlier stays. Thawed: it
  // includes the last one.
  final out = bean.isFrozen ? null : thawed;
  final last = out == null ? 0 : pausedDays(frozen, out);
  final earlier = math.max(0, bean.frozenDays - last);
  final inLast = at.isBefore(frozen)
      ? 0
      : pausedDays(frozen, out == null || at.isBefore(out) ? at : out);
  return math.max(0, raw - earlier - inLast);
}

// "12 d off roast", from two weeks on in weeks ("3 w off roast").
String daysOffRoastLabel(int days) =>
    days < 14 ? '$days d off roast' : '${days ~/ 7} w off roast';

// Freezer days to keep when freezing now: a bean thawed before freeze dates
// were recorded counts from its thaw date, so everything up to then is taken
// off to go on with the same number.
int frozenDaysWhenFreezing(Bean? bean) {
  final roast = bean?.roastDate;
  final thawed = bean?.thawedDate;
  if (roast != null && thawed != null && bean?.frozenDate == null) {
    return math.max(0, calendarDaysSince(roast, thawed));
  }
  return bean?.frozenDays ?? 0;
}

// Freezer days after thawing now. Frozen on day 10, thawed later: the thaw
// day is day 11, so the two days themselves don't count as paused; frozen and
// thawed the same day nothing changes. No known freeze date: as before.
int frozenDaysWhenThawing(Bean bean, [DateTime? now]) {
  final frozen = bean.frozenDate;
  if (frozen == null) return bean.frozenDays;
  return bean.frozenDays + pausedDays(frozen, now ?? DateTime.now());
}

// Days the ring stands still for one stay in the freezer: the freeze and the
// thaw day themselves count as fresh days.
int pausedDays(DateTime frozen, DateTime thawed) =>
    math.max(0, calendarDaysSince(frozen, thawed) - 1);

class BeanGroupHeader extends StatelessWidget {
  const BeanGroupHeader(this.roaster, {super.key});

  final String? roaster;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.dividerInset,
        14,
        AppSpacing.dividerInset,
        4,
      ),
      child: Text(
        (roaster ?? 'No roastery').toUpperCase(),
        style: TextStyle(
          color: context.colors.accent,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 1,
        ),
      ),
    );
  }
}

// Row in the bean list and picker sheet: photo (with remaining-amount ring,
// see bean_stock.dart), name, subtitle, days since roasting.
class BeanRow extends StatelessWidget {
  const BeanRow({
    super.key,
    required this.bean,
    required this.onTap,
    this.selected = false,
    this.usage = const {},
    this.onPhotoLongPress,
    this.onFrozenLongPress,
    this.onFreshLongPress,
    this.moreBags = 0,
    this.moreColor,
    this.details,
    this.ringFooter,
    this.onRingFooterTap,
  });

  /// Under the origin line, e.g. the plans to finish the bag.
  final Widget? details;

  /// Under the freshness ring, e.g. the arrow folding the plans.
  final Widget? ringFooter;

  /// With [ringFooter]: a tap on the ring or the footer (the arrow alone is
  /// too small to hit).
  final VoidCallback? onRingFooterTap;

  /// Further bags of this coffee: „+1“ next to the ring, in [moreColor], the
  /// state of the next one.
  final int moreBags;
  final Color? moreColor;

  final Bean bean;
  final VoidCallback onTap;
  // Only in the bean list: long-press on the photo = empty/full again, on
  // the snowflake = thaw, on the freshness ring = freeze.
  final VoidCallback? onPhotoLongPress;
  final VoidCallback? onFrozenLongPress;
  final VoidCallback? onFreshLongPress;
  final bool selected;
  // Grams used per bean (AppDatabase.watchBeanUsage).
  final Map<int, double> usage;

  @override
  Widget build(BuildContext context) {
    final days = daysSinceFreshnessStart(bean);
    final subtitle = beanSubtitle(bean);
    final settings = context.watch<AppSettings>();
    final showRing = settings.showFreshnessRing;
    final showStock = settings.showBeanStock;
    final emptied = bean.emptiedAt != null;
    // Marked empty by hand: like used up (remaining 0 → photo only).
    final remaining = showStock
        ? (emptied ? 0.0 : beanRemaining(bean, usage))
        : null;
    // Used up: ring empty, freshness display disappears.
    final empty = emptied || (remaining != null && remaining < 0.5);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.dividerInset,
          vertical: 10,
        ),
        child: Row(
          // Unfolded plans make the row taller: everything at the top.
          crossAxisAlignment: details == null
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _LongPress(
                  onLongPress: onPhotoLongPress,
                  child: Opacity(
                    // Make the empty mark visible, even without a remaining amount.
                    opacity: emptied ? 0.4 : 1,
                    child: showStock
                        ? BeanStockAvatar(
                            photoPath: bean.photoPath,
                            remaining: remaining,
                            total: bean.weightGrams,
                          )
                        : BeanThumbnail(
                            path: bean.photoPath,
                            size: 52,
                            circle: true,
                          ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    bean.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: context.colors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.colors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  ?details,
                ],
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 8),
              Icon(Icons.check, color: context.colors.accent, size: 18),
            ],
            if (moreBags > 0) ...[
              const SizedBox(width: 8),
              Text(
                '+$moreBags',
                style: TextStyle(
                  color: moreColor ?? context.colors.textSecondary,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (empty)
              const SizedBox.shrink()
            else if (bean.isFrozen) ...[
              const SizedBox(width: 10),
              _withFooter(
                _LongPress(
                  onLongPress: onFrozenLongPress,
                  child: showRing
                      ? const FrozenRing()
                      : Icon(
                          Icons.ac_unit,
                          color: context.colors.ice,
                          size: 18,
                        ),
                ),
              ),
            ] else if (bean.openedAt == null) ...[
              const SizedBox(width: 10),
              // Long press freezes it, like on the freshness ring.
              _withFooter(
                _LongPress(
                  onLongPress: onFreshLongPress,
                  child: showRing
                      ? const SealedRing()
                      : Icon(
                          Icons.lock_outline,
                          color: context.colors.sealed,
                          size: 18,
                        ),
                ),
              ),
            ] else if (days != null) ...[
              const SizedBox(width: 10),
              _withFooter(
                _LongPress(
                  onLongPress: onFreshLongPress,
                  child: showRing
                      ? FreshnessRing(days: days, roastLevel: bean.roastLevel)
                      : Text(
                          '$days d',
                          style: TextStyle(
                            color: context.colors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                ),
              ),
            ] else if (ringFooter != null) ...[
              // No roast date, no ring: the footer (the fold arrow) alone.
              const SizedBox(width: 10),
              _withFooter(const SizedBox(width: 40, height: 40)),
            ],
          ],
        ),
      ),
    );
  }

  // The ring with [ringFooter] right under it.
  Widget _withFooter(Widget ring) {
    final footer = ringFooter;
    if (footer == null) return ring;
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      children: [ring, const SizedBox(height: 3), footer],
    );
    final tap = onRingFooterTap;
    return tap == null
        ? column
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: tap,
            child: column,
          );
  }
}

/// Compact row for a used-up bag in the bean list: a smaller, faded photo,
/// the name and the month it ran out, so finished coffees take little room
/// next to the full rows ([BeanRow]). The photo sits centered under the big
/// photos of the full rows; long press on it releases the bag again.
class FinishedBeanRow extends StatelessWidget {
  const FinishedBeanRow({
    super.key,
    required this.bean,
    required this.onTap,
    this.onPhotoLongPress,
    this.now,
  });

  final Bean bean;
  final VoidCallback onTap;
  final VoidCallback? onPhotoLongPress;
  // Only for tests: decides when the year is shown.
  final DateTime? now;

  static const photoSize = 32.0;
  static const height = 38.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final showStock = context.watch<AppSettings>().showBeanStock;
    // Same center as the full row's photo (56 with stock ring, else 52).
    final bigPhoto = showStock ? 56.0 : 52.0;
    final lead = AppSpacing.dividerInset + (bigPhoto - photoSize) / 2;
    final when = finishedLabel(bean.emptiedAt, now ?? DateTime.now());
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: height,
        child: Padding(
          padding: EdgeInsets.only(left: lead, right: AppSpacing.dividerInset),
          child: Row(
            children: [
              _LongPress(
                onLongPress: onPhotoLongPress,
                child: Opacity(
                  opacity: 0.5,
                  child: BeanThumbnail(
                    path: bean.photoPath,
                    size: photoSize,
                    circle: true,
                  ),
                ),
              ),
              SizedBox(width: 14 + (bigPhoto - photoSize) / 2),
              Expanded(
                child: Text(
                  bean.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.textSecondary, fontSize: 13),
                ),
              ),
              if (when != null) ...[
                const SizedBox(width: 8),
                Text(
                  when,
                  style: TextStyle(color: colors.textSecondary, fontSize: 11),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

const _monthNames = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// Month a bag ran out: „Nov“ this year, „Nov 2025“ before. null without a
/// date (empty by calculation only).
String? finishedLabel(DateTime? emptiedAt, DateTime now) {
  if (emptiedAt == null) return null;
  final month = _monthNames[emptiedAt.month - 1];
  return emptiedAt.year == now.year ? month : '$month ${emptiedAt.year}';
}

// Long-press on part of the row; without a handler just the child (then
// the whole row gets the tap).
class _LongPress extends StatelessWidget {
  const _LongPress({required this.onLongPress, required this.child});

  final VoidCallback? onLongPress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final action = onLongPress;
    if (action == null) return child;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: () {
        HapticFeedback.mediumImpact();
        action();
      },
      child: child,
    );
  }
}

class BeanThumbnail extends StatelessWidget {
  const BeanThumbnail({
    super.key,
    required this.path,
    required this.size,
    this.circle = false,
    this.radius,
  });

  final String? path;
  final double size;
  // Circle instead of rounded square; [radius] overrides the rounding.
  final bool circle;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final file = path == null ? null : File(path!);
    return ClipRRect(
      borderRadius: BorderRadius.circular(
        circle ? size / 2 : radius ?? size / 4.5,
      ),
      child: SizedBox(
        width: size,
        height: size,
        child: file != null && file.existsSync()
            ? Image.file(
                file,
                fit: BoxFit.cover,
                cacheWidth: (size * 3).round(),
                errorBuilder: (_, _, _) => const _ThumbnailPlaceholder(),
              )
            : const _ThumbnailPlaceholder(),
      ),
    );
  }
}

class _ThumbnailPlaceholder extends StatelessWidget {
  const _ThumbnailPlaceholder();

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: context.colors.bg,
      child: Center(
        child: Icon(
          Icons.eco_outlined,
          color: context.colors.textTertiary,
          size: 22,
        ),
      ),
    );
  }
}

// Selection pill (type in the form, filter options).
