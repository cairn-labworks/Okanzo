import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../data/local/entity/portfolio_snapshot_entity.dart';
import '../../domain/model/net_worth_trend.dart';
import '../../domain/model/snapshot_cadence.dart';
import '../../l10n/app_localizations.dart';
import '../../util/currency_util.dart';
import '../theme/app_material.dart';
import '../theme/motion.dart';
import '../theme/theme.dart';

const List<FontFeature> _tabularFigures = <FontFeature>[
  FontFeature.tabularFigures(),
];

String _formatAmount(
  double value,
  String currency, {
  required bool hideBalances,
  required bool simpleNetWorth,
  bool maskedAsHeadline = false,
}) {
  if (hideBalances) {
    return maskedAsHeadline
        ? CurrencyUtil.masked(currency)
        : CurrencyUtil.maskShort;
  }
  return simpleNetWorth
      ? CurrencyUtil.formatCompact(value, currency)
      : CurrencyUtil.format(value, currency);
}

final Map<(String, bool), DateFormat> _trendDateFormatCache =
    <(String, bool), DateFormat>{};

DateFormat _trendDateFormat(String localeTag, {required bool withYear}) {
  final (String, bool) key = (localeTag, withYear);
  final DateFormat? cached = _trendDateFormatCache[key];
  if (cached != null) return cached;
  DateFormat format;
  try {
    format = withYear
        ? DateFormat.yMMMd(localeTag)
        : DateFormat.MMMd(localeTag);
  } on Object {
    format = withYear ? DateFormat.yMMMd('en_US') : DateFormat.MMMd('en_US');
  }
  return _trendDateFormatCache[key] = format;
}

String _formatDateLabel(
  BuildContext context,
  DateTime date, {
  required DateTime today,
  bool withYear = false,
  bool allowToday = true,
}) {
  if (allowToday &&
      PortfolioSnapshotEntity.calendarDaysBetween(date, today) == 0) {
    return 'Today'.tr(context);
  }
  final String localeTag = Localizations.localeOf(context).toLanguageTag();
  return _trendDateFormat(localeTag, withYear: withYear).format(date);
}

({String label, String? subNote}) _formatDeltaCopy(
  BuildContext context,
  TrendDelta delta,
  String currency, {
  required bool hideBalances,
  required bool simpleNetWorth,
}) {
  final AppLocalizations l10n = AppLocalizations.of(context);
  if (delta.direction == TrendDirection.flat) {
    return (
      label: hideBalances ? '0.0%' : l10n.text('No change'),
      subNote: null,
    );
  }
  final bool up = delta.direction == TrendDirection.up;
  final String sign = up ? '+' : '-';
  final double? pct = delta.percentChange;
  final String? pctText = pct == null
      ? null
      : '${delta.amountChange >= 0 ? '+' : ''}${pct.toStringAsFixed(1)}%';

  final String? subNote = pct == null && delta.startValue < -0.5
      ? (hideBalances
            ? l10n.text('Started below zero')
            : l10n
                  .text('From {amount}')
                  .replaceAll(
                    '{amount}',
                    simpleNetWorth
                        ? CurrencyUtil.formatCompact(delta.startValue, currency)
                        : CurrencyUtil.format(delta.startValue, currency),
                  ))
      : null;

  if (hideBalances) {
    return (label: pctText ?? l10n.text(up ? 'Up' : 'Down'), subNote: subNote);
  }

  final String absAmount = simpleNetWorth
      ? CurrencyUtil.formatCompact(delta.amountChange.abs(), currency)
      : CurrencyUtil.format(delta.amountChange.abs(), currency);
  final String label = pctText != null
      ? '$sign$absAmount ($pctText)'
      : '$sign$absAmount';
  return (label: label, subNote: subNote);
}

class _DeltaDirectionIcon extends StatelessWidget {
  const _DeltaDirectionIcon({
    required this.direction,
    required this.color,
    this.size = 13.5,
  });

  final TrendDirection direction;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => switch (direction) {
    TrendDirection.up => Icon(Icons.north_east, size: size, color: color),
    TrendDirection.down => Icon(Icons.south_east, size: size, color: color),
    TrendDirection.flat => DecoratedBox(
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: const SizedBox(width: 4.5, height: 4.5),
    ),
  };
}

Color _deltaForeground(TrendDirection direction, BuildContext context) {
  final FinanceColors finance = FinanceColors.of(context);
  final ColorScheme colors = Theme.of(context).colorScheme;
  return switch (direction) {
    TrendDirection.up => finance.positive,
    TrendDirection.down => finance.negative,
    TrendDirection.flat => colors.onSurfaceVariant,
  };
}

Color _deltaBackground(TrendDirection direction, BuildContext context) {
  final ThemeData theme = Theme.of(context);
  final ColorScheme colors = theme.colorScheme;
  final bool dark = theme.brightness == Brightness.dark;
  final FinanceColors finance = FinanceColors.of(context);
  return switch (direction) {
    TrendDirection.up => finance.positive.withValues(alpha: dark ? 0.22 : 0.14),
    TrendDirection.down => finance.negative.withValues(
      alpha: dark ? 0.22 : 0.14,
    ),
    TrendDirection.flat => colors.surfaceContainerHigh,
  };
}

/// Quiet single-row sparkline + plain delta strip shown at the bottom of Home's
/// NetWorthCard; tapping opens Statistics' full net worth history view.
class TrendSparklineStrip extends StatelessWidget {
  const TrendSparklineStrip({
    required this.series,
    required this.hideBalances,
    required this.simpleNetWorth,
    this.onTap,
    super.key,
  });

  final TrendSeries series;
  final bool hideBalances;
  final bool simpleNetWorth;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final FinanceColors finance = FinanceColors.of(context);
    final AppLocalizations l10n = AppLocalizations.of(context);
    final bool hasCurve = series.hasCurve;
    final TrendDelta? delta = series.overallDelta;
    final ({String label, String? subNote})? deltaCopy = delta == null
        ? null
        : _formatDeltaCopy(
            context,
            delta,
            series.displayCurrency,
            hideBalances: hideBalances,
            simpleNetWorth: simpleNetWorth,
          );
    final bool hasDelta = hasCurve && delta != null && deltaCopy != null;

    final String labelText = hasCurve
        ? l10n
              .text('{range} history')
              .replaceAll('{range}', series.range.label.tr(context))
        : l10n.text('History saved on device');

    final Widget leadingVisual = hasCurve
        ? Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox(
              width: 42,
              height: 15,
              child: RepaintBoundary(
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(
                    begin: MediaQuery.disableAnimationsOf(context) ? 1 : 0,
                    end: 1,
                  ),
                  duration: motionDuration(
                    context,
                    const Duration(milliseconds: 360),
                  ),
                  curve: emphasizedDecelerate,
                  builder: (BuildContext context, double progress, _) =>
                      CustomPaint(
                        painter: _SparklinePainter(
                          points: series.visiblePoints,
                          lineColor: finance.trendLine,
                          gridColor: colors.onSurfaceVariant.withValues(
                            alpha: 0.28,
                          ),
                          drawProgress: progress,
                        ),
                      ),
                ),
              ),
            ),
          )
        : Container(
            width: 13,
            height: 13,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: finance.trendLine.withValues(alpha: 0.20),
              shape: BoxShape.circle,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: finance.trendLine,
                shape: BoxShape.circle,
              ),
              child: const SizedBox(width: 7, height: 7),
            ),
          );

    Widget buildLabel() => Text(
      labelText,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.labelMedium?.copyWith(
        color: colors.onSurfaceVariant,
        fontWeight: FontWeight.w500,
      ),
    );

    Widget buildDeltaContent() => Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _DeltaDirectionIcon(
            direction: delta!.direction,
            color: _deltaForeground(delta.direction, context),
          ),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              deltaCopy!.label,
              key: const ValueKey<String>('net-worth-trend-strip-delta'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textDirection: TextDirection.ltr,
              style: theme.textTheme.labelMedium?.copyWith(
                color: _deltaForeground(delta.direction, context),
                fontWeight: FontWeight.w600,
                fontFeatures: _tabularFigures,
              ),
            ),
          ),
        ],
      ),
    );

    Widget buildViewText() => Text(
      l10n.text('View'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.labelMedium?.copyWith(
        color: colors.primary,
        fontWeight: FontWeight.w600,
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const SizedBox(height: 12),
        Divider(height: 1, thickness: 1, color: colors.outlineVariant),
        const SizedBox(height: 6),
        Semantics(
          button: onTap != null,
          label: l10n.text('Open net worth history in Statistics'),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const ValueKey<String>('net-worth-trend-strip'),
              borderRadius: BorderRadius.circular(11),
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 6,
                  ),
                  child: LayoutBuilder(
                    builder:
                        (BuildContext context, BoxConstraints constraints) {
                          final bool largeText =
                              MediaQuery.textScalerOf(context).scale(1) > 1.3;
                          final bool stacked =
                              largeText ||
                              (constraints.hasBoundedWidth &&
                                  constraints.maxWidth < 200.0);

                          if (stacked) {
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Row(
                                  children: <Widget>[
                                    leadingVisual,
                                    const SizedBox(width: 8),
                                    Expanded(child: buildLabel()),
                                    const SizedBox(width: 4),
                                    Icon(
                                      Icons.chevron_right,
                                      size: 16,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: <Widget>[
                                    Flexible(
                                      child: hasDelta
                                          ? buildDeltaContent()
                                          : buildViewText(),
                                    ),
                                  ],
                                ),
                              ],
                            );
                          }

                          final double leadingWidth = hasCurve ? 42.0 : 13.0;
                          const double rowChrome = 8.0 + 8.0 + 4.0 + 16.0;
                          final double available = constraints.hasBoundedWidth
                              ? math.max(
                                  0.0,
                                  constraints.maxWidth -
                                      leadingWidth -
                                      rowChrome,
                                )
                              : double.infinity;
                          final double minLabelWidth =
                              constraints.hasBoundedWidth
                              ? math.min(48.0, available * 0.24)
                              : 0.0;
                          final double maxTrailingContentWidth =
                              constraints.hasBoundedWidth
                              ? (hasDelta
                                    ? math.max(0.0, available - minLabelWidth)
                                    : math.max(0.0, available * 0.42))
                              : double.infinity;

                          return Row(
                            children: <Widget>[
                              leadingVisual,
                              const SizedBox(width: 8),
                              Expanded(child: buildLabel()),
                              const SizedBox(width: 8),
                              Flexible(
                                flex: 0,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: maxTrailingContentWidth,
                                      ),
                                      child: hasDelta
                                          ? buildDeltaContent()
                                          : Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: <Widget>[
                                                Flexible(
                                                  child: buildViewText(),
                                                ),
                                              ],
                                            ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(
                                      Icons.chevron_right,
                                      size: 16,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          );
                        },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Interactive scrubbable net-worth over time card shown at the top of
/// Statistics. Supports drag scrubbing, tap-to-pin, keyboard arrow navigation,
/// range selectors (1M/3M/6M/1Y/All), optional Assets & Liabilities overlay,
/// Hide balances, Simple net worth, and Day-1/empty states.
class NetWorthTrendCard extends StatefulWidget {
  const NetWorthTrendCard({
    required this.series,
    required this.hideBalances,
    required this.simpleNetWorth,
    required this.showBreakdownSeries,
    required this.onRangeChanged,
    required this.onToggleBreakdownSeries,
    this.portfolioId,
    this.snapshotCadence = SnapshotCadence.daily,
    this.hasHoldings = false,
    this.pinnedIndex,
    this.onPinnedIndexChanged,
    this.now,
    this.tourKey,
    this.plotTourKey,
    this.compactTourSpotlight = false,
    super.key,
  });

  final TrendSeries series;
  final int? portfolioId;
  final bool hideBalances;
  final bool simpleNetWorth;
  final bool showBreakdownSeries;
  final ValueChanged<TrendRange> onRangeChanged;
  final VoidCallback onToggleBreakdownSeries;
  final SnapshotCadence snapshotCadence;
  final bool hasHoldings;
  final int? pinnedIndex;
  final ValueChanged<int?>? onPinnedIndexChanged;
  final DateTime? now;
  final Key? tourKey;
  final Key? plotTourKey;
  final bool compactTourSpotlight;

  @override
  State<NetWorthTrendCard> createState() => _NetWorthTrendCardState();
}

class _NetWorthTrendCardState extends State<NetWorthTrendCard> {
  int? _dragIndex;
  int? _localPinnedIndex;

  int? get _effectivePinned {
    final int? raw = widget.onPinnedIndexChanged != null
        ? widget.pinnedIndex
        : _localPinnedIndex;
    if (raw == null || raw < 0 || raw >= widget.series.visiblePoints.length) {
      return null;
    }
    return raw;
  }

  void _setPinned(int? index) {
    if (widget.onPinnedIndexChanged != null) {
      widget.onPinnedIndexChanged!(index);
    } else {
      setState(() => _localPinnedIndex = index);
    }
  }

  @override
  void didUpdateWidget(NetWorthTrendCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.series.range != widget.series.range ||
        !listEquals(
          oldWidget.series.visiblePoints,
          widget.series.visiblePoints,
        )) {
      _dragIndex = null;
      _localPinnedIndex = null;
    }
  }

  void _updateDragIndex(int index) {
    if (_dragIndex == index) return;
    HapticFeedback.selectionClick();
    setState(() => _dragIndex = index);
  }

  void _clearDrag() {
    if (_dragIndex != null) {
      setState(() => _dragIndex = null);
    }
  }

  void _stepSelection(int delta) {
    final int count = widget.series.visiblePoints.length;
    if (count < 2) return;
    final int current = _effectivePinned ?? (count - 1);
    final int next = (current + delta).clamp(0, count - 1);
    if (next != current || _effectivePinned == null) {
      _setPinned(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final FinanceColors finance = FinanceColors.of(context);
    final AppLocalizations l10n = AppLocalizations.of(context);
    final TrendSeries series = widget.series;
    final DateTime today = widget.now ?? DateTime.now();

    final bool hasCurve = series.hasCurve;
    final int? pinned = hasCurve ? _effectivePinned : null;
    final int? activeIndex = hasCurve
        ? (_dragIndex ?? pinned ?? (series.visiblePoints.length - 1))
        : null;
    final bool inspecting = hasCurve && (_dragIndex != null || pinned != null);
    final TrendPoint? activePoint = activeIndex != null
        ? series.visiblePoints[activeIndex]
        : series.latestPoint;

    final TrendDelta? delta = hasCurve && activePoint != null
        ? series.deltaFor(activePoint)
        : null;
    final ({String label, String? subNote})? deltaCopy = delta == null
        ? null
        : _formatDeltaCopy(
            context,
            delta,
            series.displayCurrency,
            hideBalances: widget.hideBalances,
            simpleNetWorth: widget.simpleNetWorth,
          );

    final bool isNegative =
        activePoint != null &&
        !widget.hideBalances &&
        activePoint.netWorth < -0.005;

    final String liveSubtitle = hasCurve
        ? (series.range == TrendRange.all
              ? l10n
                    .text('All history · {count} saved')
                    .replaceAll('{count}', '${series.visiblePoints.length}')
              : l10n
                    .text('Past {range} · {count} saved')
                    .replaceAll('{range}', series.range.label.tr(context))
                    .replaceAll('{count}', '${series.visiblePoints.length}'))
        : series.isSingleSnapshot
        ? l10n.text('First balance saved on this device')
        : l10n.text('Saved privately on this device');

    final bool highlightPlot =
        widget.tourKey != null && widget.compactTourSpotlight && hasCurve;
    Widget? trendPlot;
    if (hasCurve) {
      trendPlot = _ScrubbableTrendPlot(
        series: series,
        portfolioId: widget.portfolioId,
        activeIndex: activeIndex!,
        inspecting: inspecting,
        hideBalances: widget.hideBalances,
        simpleNetWorth: widget.simpleNetWorth,
        showBreakdownSeries: widget.showBreakdownSeries,
        today: today,
        onScrubIndex: _updateDragIndex,
        onScrubEnd: _clearDrag,
        onTapIndex: (int index) {
          HapticFeedback.selectionClick();
          _setPinned(pinned == index ? null : index);
        },
        onStep: _stepSelection,
        onJumpStart: () => _setPinned(0),
        onJumpEnd: () => _setPinned(series.visiblePoints.length - 1),
        onClearPin: () => _setPinned(null),
      );
      if (widget.plotTourKey != null) {
        trendPlot = SizedBox(key: widget.plotTourKey, child: trendPlot);
      }
      if (highlightPlot) {
        trendPlot = SizedBox(key: widget.tourKey, child: trendPlot);
      }
    }

    final Widget card = AppCard(
      key: const ValueKey<String>('net-worth-trend-card'),
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(shapeLarge),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Net worth history'.tr(context),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      if (inspecting && activePoint != null)
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            DecoratedBox(
                              key: const ValueKey<String>(
                                'trend-inspect-date-pill',
                              ),
                              decoration: BoxDecoration(
                                color: colors.primaryContainer,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                child: Text(
                                  activePoint.isConverted
                                      ? '${_formatDateLabel(context, activePoint.date, today: today, withYear: true)} · ${l10n.text('from {currency}').replaceAll('{currency}', activePoint.sourceCurrency)}'
                                      : _formatDateLabel(
                                          context,
                                          activePoint.date,
                                          today: today,
                                          withYear: true,
                                        ),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.onPrimaryContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                            if (pinned != null && _dragIndex == null)
                              Material(
                                type: MaterialType.transparency,
                                child: InkWell(
                                  key: const ValueKey<String>(
                                    'trend-reset-inspect',
                                  ),
                                  borderRadius: BorderRadius.circular(999),
                                  onTap: () => _setPinned(null),
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: colors.surface,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: colors.outlineVariant,
                                      ),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      child: Text(
                                        'Latest'.tr(context),
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: colors.primary,
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        )
                      else
                        Text(
                          liveSubtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontFeatures: _tabularFigures,
                          ),
                        ),
                    ],
                  ),
                ),
                if (hasCurve) ...<Widget>[
                  const SizedBox(width: 8),
                  _SeriesOverlayToggle(
                    active: widget.showBreakdownSeries,
                    onTap: widget.onToggleBreakdownSeries,
                  ),
                ],
              ],
            ),
            if (activePoint != null) ...<Widget>[
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: <Widget>[
                  BalanceVeilSwitch(
                    valueKey:
                        '${series.range.label}:${widget.simpleNetWorth}:${series.displayCurrency}:${widget.portfolioId ?? ''}',
                    masked: widget.hideBalances,
                    travel: 5,
                    child: Text(
                      _formatAmount(
                        activePoint.netWorth,
                        series.displayCurrency,
                        hideBalances: widget.hideBalances,
                        simpleNetWorth: widget.simpleNetWorth,
                        maskedAsHeadline: true,
                      ),
                      key: const ValueKey<String>('trend-headline-value'),
                      textDirection: TextDirection.ltr,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontSize: 27,
                        height: 1.15,
                        letterSpacing: -0.9,
                        fontWeight: FontWeight.w600,
                        color: isNegative ? finance.negative : colors.primary,
                        fontFeatures: _tabularFigures,
                      ),
                    ),
                  ),
                  if (delta != null && deltaCopy != null)
                    _DeltaPill(
                      key: const ValueKey<String>('trend-delta-pill'),
                      text: deltaCopy.label,
                      direction: delta.direction,
                    ),
                ],
              ),
              if (deltaCopy?.subNote != null) ...<Widget>[
                const SizedBox(height: 3),
                Text(
                  deltaCopy!.subNote!,
                  key: const ValueKey<String>('trend-delta-subnote'),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontFeatures: _tabularFigures,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              if (MediaQuery.textScalerOf(context).scale(1) > 1.3) ...<Widget>[
                _BreakdownChip(
                  key: const ValueKey<String>('trend-assets-chip'),
                  label: 'Assets'.tr(context),
                  value: _formatAmount(
                    activePoint.totalAssets,
                    series.displayCurrency,
                    hideBalances: widget.hideBalances,
                    simpleNetWorth: widget.simpleNetWorth,
                  ),
                  accent: finance.positive,
                ),
                const SizedBox(height: 8),
                _BreakdownChip(
                  key: const ValueKey<String>('trend-liabilities-chip'),
                  label: 'Liabilities'.tr(context),
                  value: _formatAmount(
                    activePoint.totalLiabilities,
                    series.displayCurrency,
                    hideBalances: widget.hideBalances,
                    simpleNetWorth: widget.simpleNetWorth,
                  ),
                  accent: finance.negative,
                ),
              ] else
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _BreakdownChip(
                        key: const ValueKey<String>('trend-assets-chip'),
                        label: 'Assets'.tr(context),
                        value: _formatAmount(
                          activePoint.totalAssets,
                          series.displayCurrency,
                          hideBalances: widget.hideBalances,
                          simpleNetWorth: widget.simpleNetWorth,
                        ),
                        accent: finance.positive,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _BreakdownChip(
                        key: const ValueKey<String>('trend-liabilities-chip'),
                        label: 'Liabilities'.tr(context),
                        value: _formatAmount(
                          activePoint.totalLiabilities,
                          series.displayCurrency,
                          hideBalances: widget.hideBalances,
                          simpleNetWorth: widget.simpleNetWorth,
                        ),
                        accent: finance.negative,
                      ),
                    ),
                  ],
                ),
            ],
            if (hasCurve) ...<Widget>[
              const SizedBox(height: 14),
              trendPlot!,
              const SizedBox(height: 12),
              _RangeSelectorBar(
                selected: series.range,
                totalSpanDays: series.totalSpanDays,
                onSelected: widget.onRangeChanged,
              ),
              const SizedBox(height: 9),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    series.isShorterThanRange
                        ? l10n
                              .text('Showing all {days} days recorded so far')
                              .replaceAll('{days}', '${series.totalSpanDays}')
                        : l10n.text('Drag or tap curve to inspect'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  if (series.hasConvertedPoints)
                    DecoratedBox(
                      key: const ValueKey<String>('trend-fx-provenance'),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.info_outline,
                              size: 12,
                              color: colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              series.hasApproximateConversions
                                  ? l10n.text(
                                      'Some historical values are approximate',
                                    )
                                  : l10n.text('Converted via cached FX'),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ] else ...<Widget>[
              const SizedBox(height: 12),
              _TrendInitialState(
                series: series,
                today: today,
                snapshotCadence: widget.snapshotCadence,
                hasHoldings: widget.hasHoldings,
              ),
            ],
          ],
        ),
      ),
    );
    if (widget.tourKey != null && !highlightPlot) {
      return SizedBox(key: widget.tourKey, child: card);
    }
    return card;
  }
}

class _DeltaPill extends StatelessWidget {
  const _DeltaPill({required this.text, required this.direction, super.key});

  final String text;
  final TrendDirection direction;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color foreground = _deltaForeground(direction, context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _deltaBackground(direction, context),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _DeltaDirectionIcon(
                direction: direction,
                color: foreground,
                size: 13,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: foreground,
                    fontFeatures: _tabularFigures,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BreakdownChip extends StatelessWidget {
  const _BreakdownChip({
    required this.label,
    required this.value,
    required this.accent,
    super.key,
  });

  final String label;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: Color.lerp(colors.outlineVariant, accent, 0.35)!,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final double maxValueWidth = constraints.hasBoundedWidth
                ? math.max(
                    0.0,
                    math.min(
                      constraints.maxWidth - 18.0,
                      constraints.maxWidth * 0.68,
                    ),
                  )
                : double.infinity;
            return Row(
              children: <Widget>[
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: accent,
                    shape: BoxShape.circle,
                  ),
                  child: const SizedBox(width: 6, height: 6),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxValueWidth),
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    textDirection: TextDirection.ltr,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w600,
                      fontFeatures: _tabularFigures,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SeriesOverlayToggle extends StatelessWidget {
  const _SeriesOverlayToggle({required this.active, required this.onTap});

  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final FinanceColors finance = FinanceColors.of(context);
    return Tooltip(
      message: 'Show assets and liabilities lines'.tr(context),
      child: Semantics(
        button: true,
        toggled: active,
        label: 'Show assets and liabilities lines'.tr(context),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: const ValueKey<String>('trend-series-toggle'),
            borderRadius: BorderRadius.circular(999),
            onTap: onTap,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: active ? colors.primaryContainer : colors.surface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: active
                      ? Color.lerp(colors.outlineVariant, colors.primary, 0.45)!
                      : colors.outlineVariant,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: finance.positive,
                        shape: BoxShape.circle,
                      ),
                      child: const SizedBox(width: 5, height: 5),
                    ),
                    const SizedBox(width: 2.5),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: finance.negative,
                        shape: BoxShape.circle,
                      ),
                      child: const SizedBox(width: 5, height: 5),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'A & L',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: active
                            ? colors.onPrimaryContainer
                            : colors.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RangeSelectorBar extends StatelessWidget {
  const _RangeSelectorBar({
    required this.selected,
    required this.totalSpanDays,
    required this.onSelected,
  });

  final TrendRange selected;
  final int totalSpanDays;
  final ValueChanged<TrendRange> onSelected;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final int selectedIndex = TrendRange.values.indexOf(selected);
    final int count = TrendRange.values.length;
    final double t = count > 1 ? selectedIndex / (count - 1) : 0.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3.5),
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: AnimatedAlign(
                alignment: AlignmentDirectional.lerp(
                  AlignmentDirectional.centerStart,
                  AlignmentDirectional.centerEnd,
                  t,
                )!,
                duration: motionDuration(
                  context,
                  const Duration(milliseconds: 200),
                ),
                curve: emphasizedDecelerate,
                child: FractionallySizedBox(
                  widthFactor: 1 / count,
                  heightFactor: 1,
                  child: DecoratedBox(
                    key: const ValueKey<String>('trend-range-thumb'),
                    decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(9.5),
                    ),
                  ),
                ),
              ),
            ),
            Row(
              children: <Widget>[
                for (final TrendRange range in TrendRange.values)
                  Expanded(
                    child: _RangeChip(
                      range: range,
                      selected: range == selected,
                      isShorterThanWindow:
                          range.days != null && totalSpanDays < range.days! - 2,
                      onTap: () => onSelected(range),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RangeChip extends StatelessWidget {
  const _RangeChip({
    required this.range,
    required this.selected,
    required this.isShorterThanWindow,
    required this.onTap,
  });

  final TrendRange range;
  final bool selected;
  final bool isShorterThanWindow;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final String label = range == TrendRange.all
        ? 'All'.tr(context)
        : range.label;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey<String>('trend-range-${range.label}'),
          borderRadius: BorderRadius.circular(9.5),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 32),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
            child: Opacity(
              opacity: selected || !isShorterThanWindow ? 1.0 : 0.62,
              child: AnimatedDefaultTextStyle(
                duration: motionDuration(
                  context,
                  const Duration(milliseconds: 180),
                ),
                curve: emphasizedDecelerate,
                style: (theme.textTheme.labelSmall ?? const TextStyle())
                    .copyWith(
                      fontWeight: FontWeight.w600,
                      color: selected
                          ? colors.onPrimaryContainer
                          : colors.onSurfaceVariant,
                    ),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TrendInitialState extends StatelessWidget {
  const _TrendInitialState({
    required this.series,
    required this.today,
    required this.snapshotCadence,
    this.hasHoldings = false,
  });

  final TrendSeries series;
  final DateTime today;
  final SnapshotCadence snapshotCadence;
  final bool hasHoldings;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final FinanceColors finance = FinanceColors.of(context);
    final AppLocalizations l10n = AppLocalizations.of(context);
    final TrendPoint? only = series.isSingleSnapshot
        ? series.allPoints.single
        : null;

    return Container(
      key: const ValueKey<String>('trend-empty-state'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        children: <Widget>[
          if (only != null) ...<Widget>[
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.check,
                      size: 13,
                      color: colors.onPrimaryContainer,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      l10n
                          .text('Saved on device · {date}')
                          .replaceAll(
                            '{date}',
                            _formatDateLabel(
                              context,
                              only.date,
                              today: today,
                              withYear: true,
                            ),
                          ),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onPrimaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          SizedBox(
            height: 44,
            width: 220,
            child: CustomPaint(
              painter: _InitialDotPainter(
                hasPoint: only != null,
                dotColor: finance.trendLine,
                surfaceColor: colors.surface,
                lineColor: colors.onSurfaceVariant.withValues(alpha: 0.28),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            only != null
                ? 'Your history starts today'.tr(context)
                : 'No history yet'.tr(context),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: Text(
              only != null
                  ? switch (snapshotCadence) {
                      SnapshotCadence.daily =>
                        'Okanzo saves one daily balance privately on this '
                                'device. Your chart appears once a second '
                                'day is saved.'
                            .tr(context),
                      SnapshotCadence.weekly =>
                        'Okanzo saves one weekly balance privately on this '
                                'device. Your chart appears once a second '
                                'week is saved.'
                            .tr(context),
                      SnapshotCadence.monthly =>
                        'Okanzo saves one monthly balance privately on this '
                                'device. Your chart appears once a second '
                                'month is saved.'
                            .tr(context),
                    }
                  : hasHoldings
                  ? 'Your next balance will be saved automatically on this '
                            'device.'
                        .tr(context)
                  : 'Add a holding to save your first balance on this device.'
                        .tr(context),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TrendGeometry {
  _TrendGeometry({
    required this.points,
    required this.showBreakdownSeries,
    required this.dayOffsets,
    required this.totalDays,
    required this.minVal,
    required this.maxVal,
  });

  factory _TrendGeometry.compute(
    List<TrendPoint> points, {
    required bool showBreakdownSeries,
  }) {
    final DateTime firstDate = points.first.date;
    final List<int> dayOffsets = List<int>.generate(
      points.length,
      (int i) => PortfolioSnapshotEntity.calendarDaysBetween(
        firstDate,
        points[i].date,
      ),
      growable: false,
    );
    final int totalDays = math.max(1, dayOffsets.last);

    double minVal = double.infinity;
    double maxVal = double.negativeInfinity;
    void include(double v) {
      if (v < minVal) minVal = v;
      if (v > maxVal) maxVal = v;
    }

    for (final TrendPoint point in points) {
      include(point.netWorth);
      if (showBreakdownSeries) {
        include(point.totalAssets);
        include(point.totalLiabilities);
      }
    }
    if ((maxVal - minVal).abs() < 1) {
      final double pad = math.max(minVal.abs() * 0.08, 1000);
      minVal -= pad;
      maxVal += pad;
    } else {
      final double span = maxVal - minVal;
      minVal -= span * 0.09;
      maxVal += span * 0.09;
    }

    return _TrendGeometry(
      points: points,
      showBreakdownSeries: showBreakdownSeries,
      dayOffsets: dayOffsets,
      totalDays: totalDays,
      minVal: minVal,
      maxVal: maxVal,
    );
  }

  final List<TrendPoint> points;
  final bool showBreakdownSeries;
  final List<int> dayOffsets;
  final int totalDays;
  final double minVal;
  final double maxVal;

  double xForIndex(int index, double padLeft, double plotW) =>
      padLeft + (dayOffsets[index] / totalDays) * plotW;

  double yForValue(double value, double padTop, double plotH) =>
      padTop + plotH - ((value - minVal) / (maxVal - minVal)) * plotH;

  /// Binary-searches the point whose plotted X is nearest [localX].
  int nearestIndex(
    double localX,
    double width,
    double padLeft,
    double padRight,
  ) {
    final int length = dayOffsets.length;
    if (length <= 1) return 0;
    final double plotW = math.max(1, width - padLeft - padRight);
    final double targetDay = ((localX - padLeft) / plotW) * totalDays;
    if (targetDay <= dayOffsets.first) return 0;
    if (targetDay >= dayOffsets.last) return length - 1;
    int low = 0;
    int high = length - 1;
    while (low < high) {
      final int mid = (low + high) >> 1;
      if (dayOffsets[mid] < targetDay) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    if (low == 0) return 0;
    final double leftDist = (targetDay - dayOffsets[low - 1]).abs();
    final double rightDist = (dayOffsets[low] - targetDay).abs();
    return leftDist <= rightDist ? low - 1 : low;
  }
}

class _ScrubbableTrendPlot extends StatefulWidget {
  const _ScrubbableTrendPlot({
    required this.series,
    this.portfolioId,
    required this.activeIndex,
    required this.inspecting,
    required this.hideBalances,
    required this.simpleNetWorth,
    required this.showBreakdownSeries,
    required this.today,
    required this.onScrubIndex,
    required this.onScrubEnd,
    required this.onTapIndex,
    required this.onStep,
    required this.onJumpStart,
    required this.onJumpEnd,
    required this.onClearPin,
  });

  final TrendSeries series;
  final int? portfolioId;
  final int activeIndex;
  final bool inspecting;
  final bool hideBalances;
  final bool simpleNetWorth;
  final bool showBreakdownSeries;
  final DateTime today;
  final ValueChanged<int> onScrubIndex;
  final VoidCallback onScrubEnd;
  final ValueChanged<int> onTapIndex;
  final ValueChanged<int> onStep;
  final VoidCallback onJumpStart;
  final VoidCallback onJumpEnd;
  final VoidCallback onClearPin;

  @override
  State<_ScrubbableTrendPlot> createState() => _ScrubbableTrendPlotState();
}

class _ScrubbableTrendPlotState extends State<_ScrubbableTrendPlot>
    with TickerProviderStateMixin {
  static const double _chartHeight = 162;
  static const double _padLeft = 8;
  static const double _padTop = 14;
  static const double _padBottom = 10;

  late _TrendGeometry _geometry;
  late final AnimationController _drawController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );
  late final Animation<double> _drawProgress = _drawController.drive(
    CurveTween(curve: emphasizedDecelerate),
  );
  late final AnimationController _breakdownController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: widget.showBreakdownSeries ? 1 : 0,
  );
  late final Animation<double> _breakdownOpacity = _breakdownController.drive(
    CurveTween(curve: emphasizedDecelerate),
  );
  late final Listenable _basePaintAnimation = Listenable.merge(<Listenable>[
    _drawProgress,
    _breakdownOpacity,
  ]);
  bool _drawStarted = false;

  @override
  void initState() {
    super.initState();
    _geometry = _TrendGeometry.compute(
      widget.series.visiblePoints,
      showBreakdownSeries: widget.showBreakdownSeries,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _drawController.value = 1;
      _breakdownController.value = widget.showBreakdownSeries ? 1 : 0;
      _drawStarted = true;
    } else if (!_drawStarted) {
      _drawStarted = true;
      _drawController.forward();
    }
  }

  @override
  void didUpdateWidget(_ScrubbableTrendPlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool reduced = MediaQuery.disableAnimationsOf(context);
    final bool shouldRedrawCurve =
        oldWidget.series.range != widget.series.range ||
        oldWidget.series.displayCurrency != widget.series.displayCurrency ||
        oldWidget.portfolioId != widget.portfolioId;
    final bool pointsChanged =
        shouldRedrawCurve ||
        (!identical(
              oldWidget.series.visiblePoints,
              widget.series.visiblePoints,
            ) &&
            !listEquals(
              oldWidget.series.visiblePoints,
              widget.series.visiblePoints,
            ));
    if (oldWidget.showBreakdownSeries != widget.showBreakdownSeries ||
        pointsChanged) {
      _geometry = _TrendGeometry.compute(
        widget.series.visiblePoints,
        showBreakdownSeries: widget.showBreakdownSeries,
      );
    }
    if (reduced) {
      _drawController.value = 1;
      _breakdownController.value = widget.showBreakdownSeries ? 1 : 0;
      return;
    }
    if (shouldRedrawCurve) {
      _drawController.forward(from: 0);
    }
    if (oldWidget.showBreakdownSeries != widget.showBreakdownSeries) {
      if (widget.showBreakdownSeries) {
        _breakdownController.forward();
      } else {
        _breakdownController.reverse();
      }
    }
  }

  @override
  void dispose() {
    _drawController.dispose();
    _breakdownController.dispose();
    super.dispose();
  }

  double _padRight() => widget.hideBalances ? 10 : 58;

  int _nearestIndex(double localX, double width) =>
      _geometry.nearestIndex(localX, width, _padLeft, _padRight());

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final FinanceColors finance = FinanceColors.of(context);
    final AppLocalizations l10n = AppLocalizations.of(context);
    final TrendSeries series = widget.series;
    final List<TrendPoint> points = series.visiblePoints;
    final int activeIndex = widget.activeIndex;
    final TrendPoint activePoint = points[activeIndex];
    final DateTime startDate = points.first.date;
    final DateTime endDate = points.last.date;
    final int spanDays = _geometry.dayOffsets.last;
    final DateTime midDate = PortfolioSnapshotEntity.addCalendarDays(
      startDate,
      (spanDays / 2).round(),
    );
    final bool showYear = startDate.year != endDate.year;

    String semanticTextFor(TrendPoint point) {
      final String dateText = _formatDateLabel(
        context,
        point.date,
        today: widget.today,
        withYear: true,
      );
      return widget.hideBalances
          ? '$dateText: ${l10n.text('Balances hidden')}'
          : '$dateText: ${l10n.text('Net worth')} '
                '${_formatAmount(point.netWorth, series.displayCurrency, hideBalances: false, simpleNetWorth: widget.simpleNetWorth)}, '
                '${l10n.text('Assets')} '
                '${_formatAmount(point.totalAssets, series.displayCurrency, hideBalances: false, simpleNetWorth: widget.simpleNetWorth)}, '
                '${l10n.text('Liabilities')} '
                '${_formatAmount(point.totalLiabilities, series.displayCurrency, hideBalances: false, simpleNetWorth: widget.simpleNetWorth)}';
    }

    final String semanticValue = semanticTextFor(activePoint);
    final String? increasedSemanticValue = activeIndex < points.length - 1
        ? semanticTextFor(points[activeIndex + 1])
        : null;
    final String? decreasedSemanticValue = activeIndex > 0
        ? semanticTextFor(points[activeIndex - 1])
        : null;
    final double padRight = _padRight();

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Focus(
        onKeyEvent: (FocusNode node, KeyEvent event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            widget.onStep(-1);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            widget.onStep(1);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.home) {
            widget.onJumpStart();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.end) {
            widget.onJumpEnd();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.escape) {
            widget.onClearPin();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Builder(
          builder: (BuildContext focusContext) {
            final bool focused = Focus.of(focusContext).hasFocus;
            return Semantics(
              slider: true,
              label: l10n.text('Net worth history chart'),
              value: semanticValue,
              increasedValue: increasedSemanticValue,
              decreasedValue: decreasedSemanticValue,
              onIncrease: increasedSemanticValue != null
                  ? () => widget.onStep(1)
                  : null,
              onDecrease: decreasedSemanticValue != null
                  ? () => widget.onStep(-1)
                  : null,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: focused
                      ? Border.all(color: colors.primary, width: 1.5)
                      : null,
                ),
                child: Column(
                  children: <Widget>[
                    LayoutBuilder(
                      builder:
                          (BuildContext context, BoxConstraints constraints) {
                            final double width = constraints.maxWidth;
                            return GestureDetector(
                              key: const ValueKey<String>('trend-chart-canvas'),
                              behavior: HitTestBehavior.opaque,
                              onHorizontalDragStart: (DragStartDetails d) =>
                                  widget.onScrubIndex(
                                    _nearestIndex(d.localPosition.dx, width),
                                  ),
                              onHorizontalDragUpdate: (DragUpdateDetails d) =>
                                  widget.onScrubIndex(
                                    _nearestIndex(d.localPosition.dx, width),
                                  ),
                              onHorizontalDragEnd: (_) => widget.onScrubEnd(),
                              onHorizontalDragCancel: widget.onScrubEnd,
                              onTapUp: (TapUpDetails d) => widget.onTapIndex(
                                _nearestIndex(d.localPosition.dx, width),
                              ),
                              child: SizedBox(
                                width: width,
                                height: _chartHeight,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: <Widget>[
                                    // Static curves, grid, area gradient and
                                    // Y-axis stay cached across scrub frames.
                                    RepaintBoundary(
                                      child: AnimatedBuilder(
                                        animation: _basePaintAnimation,
                                        builder: (BuildContext context, _) =>
                                            CustomPaint(
                                              painter: _TrendBasePainter(
                                                geometry: _geometry,
                                                displayCurrency:
                                                    series.displayCurrency,
                                                hideBalances:
                                                    widget.hideBalances,
                                                showBreakdownSeries:
                                                    widget.showBreakdownSeries,
                                                drawProgress:
                                                    _drawProgress.value,
                                                breakdownOpacity:
                                                    _breakdownOpacity.value,
                                                trendColor: finance.trendLine,
                                                positiveColor: finance.positive,
                                                negativeColor: finance.negative,
                                                gridColor: colors
                                                    .onSurfaceVariant
                                                    .withValues(alpha: 0.14),
                                                axisLabelStyle:
                                                    theme.textTheme.labelSmall
                                                        ?.copyWith(
                                                          fontSize: 10,
                                                          color: colors
                                                              .onSurfaceVariant,
                                                          fontFeatures:
                                                              _tabularFigures,
                                                        ) ??
                                                    TextStyle(
                                                      fontSize: 10,
                                                      color: colors
                                                          .onSurfaceVariant,
                                                    ),
                                                textScaler:
                                                    MediaQuery.textScalerOf(
                                                      context,
                                                    ),
                                                padLeft: _padLeft,
                                                padRight: padRight,
                                                padTop: _padTop,
                                                padBottom: _padBottom,
                                              ),
                                            ),
                                      ),
                                    ),
                                    CustomPaint(
                                      painter: _TrendOverlayPainter(
                                        geometry: _geometry,
                                        activeIndex: activeIndex,
                                        inspecting: widget.inspecting,
                                        showBreakdownSeries:
                                            widget.showBreakdownSeries,
                                        trendColor: finance.trendLine,
                                        positiveColor: finance.positive,
                                        negativeColor: finance.negative,
                                        surfaceColor: colors.surface,
                                        padLeft: _padLeft,
                                        padRight: padRight,
                                        padTop: _padTop,
                                        padBottom: _padBottom,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(_padLeft, 4, padRight, 0),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              _formatDateLabel(
                                context,
                                startDate,
                                today: widget.today,
                                withYear: showYear,
                                allowToday: false,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 10.5,
                                color: colors.onSurfaceVariant,
                                fontFeatures: _tabularFigures,
                              ),
                            ),
                          ),
                          if (points.length >= 4 &&
                              spanDays >= 3 &&
                              MediaQuery.textScalerOf(context).scale(1) <=
                                  1.3) ...<Widget>[
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                _formatDateLabel(
                                  context,
                                  midDate,
                                  today: widget.today,
                                  allowToday: false,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: 10.5,
                                  color: colors.onSurfaceVariant,
                                  fontFeatures: _tabularFigures,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              _formatDateLabel(
                                context,
                                endDate,
                                today: widget.today,
                                allowToday: true,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 10.5,
                                color: colors.onSurfaceVariant,
                                fontFeatures: _tabularFigures,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

Path _buildMonotonePath(List<({double x, double y})> coords) {
  final Path path = Path();
  if (coords.isEmpty) return path;
  path.moveTo(coords.first.x, coords.first.y);
  final List<CubicCurveSegment> segments = computeMonotoneCubicSegments(coords);
  for (final CubicCurveSegment s in segments) {
    path.cubicTo(s.c1x, s.c1y, s.c2x, s.c2y, s.x2, s.y2);
  }
  return path;
}

void _drawDashedPath(
  Canvas canvas,
  Path source,
  Paint paint, {
  double dash = 4,
  double gap = 3.5,
}) {
  final Path combined = Path();
  for (final PathMetric metric in source.computeMetrics()) {
    double distance = 0;
    while (distance < metric.length) {
      final double end = math.min(distance + dash, metric.length);
      combined.addPath(metric.extractPath(distance, end), Offset.zero);
      distance = end + gap;
    }
  }
  canvas.drawPath(combined, paint);
}

void _drawDashedHorizontalLine(
  Canvas canvas, {
  required double startX,
  required double endX,
  required double y,
  required Paint paint,
  double dash = 3,
  double gap = 4,
}) {
  double x = startX;
  while (x < endX) {
    final double segEnd = math.min(x + dash, endX);
    canvas.drawLine(Offset(x, y), Offset(segEnd, y), paint);
    x = segEnd + gap;
  }
}

void _drawDashedVerticalLine(
  Canvas canvas, {
  required double x,
  required double startY,
  required double endY,
  required Paint paint,
  double dash = 3,
  double gap = 3,
}) {
  double y = startY;
  while (y < endY) {
    final double segEnd = math.min(y + dash, endY);
    canvas.drawLine(Offset(x, y), Offset(x, segEnd), paint);
    y = segEnd + gap;
  }
}

class _TrendBasePainter extends CustomPainter {
  const _TrendBasePainter({
    required this.geometry,
    required this.displayCurrency,
    required this.hideBalances,
    required this.showBreakdownSeries,
    this.drawProgress = 1.0,
    this.breakdownOpacity = 1.0,
    required this.trendColor,
    required this.positiveColor,
    required this.negativeColor,
    required this.gridColor,
    required this.axisLabelStyle,
    required this.textScaler,
    required this.padLeft,
    required this.padRight,
    required this.padTop,
    required this.padBottom,
  });

  final _TrendGeometry geometry;
  final String displayCurrency;
  final bool hideBalances;
  final bool showBreakdownSeries;
  final double drawProgress;
  final double breakdownOpacity;
  final Color trendColor;
  final Color positiveColor;
  final Color negativeColor;
  final Color gridColor;
  final TextStyle axisLabelStyle;
  final TextScaler textScaler;
  final double padLeft;
  final double padRight;
  final double padTop;
  final double padBottom;

  @override
  void paint(Canvas canvas, Size size) {
    final List<TrendPoint> points = geometry.points;
    if (points.length < 2) return;
    final double plotW = math.max(1, size.width - padLeft - padRight);
    final double plotH = math.max(1, size.height - padTop - padBottom);
    final double baselineY = padTop + plotH;
    final double minVal = geometry.minVal;
    final double maxVal = geometry.maxVal;

    double mapY(double value) => geometry.yForValue(value, padTop, plotH);

    final List<({double x, double y})> netCoords =
        List<({double x, double y})>.generate(
          points.length,
          (int i) => (
            x: geometry.xForIndex(i, padLeft, plotW),
            y: mapY(points[i].netWorth),
          ),
          growable: false,
        );

    // Gridlines and compact Y-axis ticks (masked away when hideBalances is on).
    final Paint gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    final List<double> ticks = <double>[
      maxVal - (maxVal - minVal) * 0.12,
      (maxVal + minVal) / 2,
      minVal + (maxVal - minVal) * 0.12,
    ];
    for (final double tick in ticks) {
      final double y = mapY(tick);
      canvas.drawLine(
        Offset(padLeft, y),
        Offset(padLeft + plotW, y),
        gridPaint,
      );
      if (!hideBalances) {
        final TextPainter tp = TextPainter(
          text: TextSpan(
            text: CurrencyUtil.formatCompact(tick, displayCurrency),
            style: axisLabelStyle,
          ),
          textDirection: TextDirection.ltr,
          textScaler: textScaler,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: math.max(0, padRight - 4));
        tp.paint(canvas, Offset(size.width - tp.width - 2, y - tp.height / 2));
        tp.dispose();
      }
    }

    // Dashed zero baseline when the series crosses below zero.
    if (minVal < 0 && maxVal > 0) {
      _drawDashedHorizontalLine(
        canvas,
        startX: padLeft,
        endX: padLeft + plotW,
        y: mapY(0),
        paint: Paint()
          ..color = negativeColor.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
        dash: 3,
        gap: 4,
      );
    }

    // Monotone net-worth curve + calm sage vertical area gradient.
    final double clampedDraw = drawProgress.clamp(0.0, 1.0);
    final Path netPath = _buildMonotonePath(netCoords);
    final Path areaPath = Path.from(netPath)
      ..lineTo(netCoords.last.x, baselineY)
      ..lineTo(netCoords.first.x, baselineY)
      ..close();
    final Paint areaPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          trendColor.withValues(alpha: 0.22 * clampedDraw),
          trendColor.withValues(alpha: 0.01 * clampedDraw),
        ],
      ).createShader(Rect.fromLTWH(padLeft, padTop, plotW, plotH));
    canvas.drawPath(areaPath, areaPaint);

    // Optional dashed Assets & Liabilities overlay lines.
    final double overlayAlpha = breakdownOpacity.clamp(0.0, 1.0);
    if (showBreakdownSeries && overlayAlpha > 0.01) {
      final List<({double x, double y})> assetCoords =
          List<({double x, double y})>.generate(
            points.length,
            (int i) => (x: netCoords[i].x, y: mapY(points[i].totalAssets)),
            growable: false,
          );
      final List<({double x, double y})> liabCoords =
          List<({double x, double y})>.generate(
            points.length,
            (int i) => (x: netCoords[i].x, y: mapY(points[i].totalLiabilities)),
            growable: false,
          );
      _drawDashedPath(
        canvas,
        _buildMonotonePath(assetCoords),
        Paint()
          ..color = positiveColor.withValues(alpha: 0.78 * overlayAlpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..strokeCap = StrokeCap.round,
        dash: 4,
        gap: 3,
      );
      _drawDashedPath(
        canvas,
        _buildMonotonePath(liabCoords),
        Paint()
          ..color = negativeColor.withValues(alpha: 0.78 * overlayAlpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..strokeCap = StrokeCap.round,
        dash: 4,
        gap: 3,
      );
    }

    Path drawnNetPath = netPath;
    if (clampedDraw < 0.999) {
      drawnNetPath = Path();
      for (final PathMetric metric in netPath.computeMetrics()) {
        drawnNetPath.addPath(
          metric.extractPath(0, metric.length * clampedDraw),
          Offset.zero,
        );
      }
    }

    canvas.drawPath(
      drawnNetPath,
      Paint()
        ..color = trendColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.35
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_TrendBasePainter oldDelegate) =>
      oldDelegate.hideBalances != hideBalances ||
      oldDelegate.showBreakdownSeries != showBreakdownSeries ||
      oldDelegate.drawProgress != drawProgress ||
      oldDelegate.breakdownOpacity != breakdownOpacity ||
      oldDelegate.displayCurrency != displayCurrency ||
      oldDelegate.trendColor != trendColor ||
      oldDelegate.positiveColor != positiveColor ||
      oldDelegate.negativeColor != negativeColor ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.axisLabelStyle != axisLabelStyle ||
      oldDelegate.textScaler != textScaler ||
      oldDelegate.padLeft != padLeft ||
      oldDelegate.padRight != padRight ||
      oldDelegate.padTop != padTop ||
      oldDelegate.padBottom != padBottom ||
      (!identical(oldDelegate.geometry, geometry) &&
          !listEquals(oldDelegate.geometry.points, geometry.points));
}

class _TrendOverlayPainter extends CustomPainter {
  const _TrendOverlayPainter({
    required this.geometry,
    required this.activeIndex,
    required this.inspecting,
    required this.showBreakdownSeries,
    required this.trendColor,
    required this.positiveColor,
    required this.negativeColor,
    required this.surfaceColor,
    required this.padLeft,
    required this.padRight,
    required this.padTop,
    required this.padBottom,
  });

  final _TrendGeometry geometry;
  final int activeIndex;
  final bool inspecting;
  final bool showBreakdownSeries;
  final Color trendColor;
  final Color positiveColor;
  final Color negativeColor;
  final Color surfaceColor;
  final double padLeft;
  final double padRight;
  final double padTop;
  final double padBottom;

  @override
  void paint(Canvas canvas, Size size) {
    final List<TrendPoint> points = geometry.points;
    if (points.length < 2) return;
    final double plotW = math.max(1, size.width - padLeft - padRight);
    final double plotH = math.max(1, size.height - padTop - padBottom);
    final double baselineY = padTop + plotH;

    final int idx = activeIndex.clamp(0, points.length - 1);
    final TrendPoint activePoint = points[idx];
    final double x = geometry.xForIndex(idx, padLeft, plotW);
    final double netY = geometry.yForValue(activePoint.netWorth, padTop, plotH);

    if (inspecting) {
      _drawDashedVerticalLine(
        canvas,
        x: x,
        startY: padTop,
        endY: baselineY,
        paint: Paint()
          ..color = trendColor.withValues(alpha: 0.72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.15,
        dash: 3,
        gap: 3,
      );
      if (showBreakdownSeries) {
        final Paint ringPaint = Paint()
          ..color = surfaceColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5;
        final double assetY = geometry.yForValue(
          activePoint.totalAssets,
          padTop,
          plotH,
        );
        final double liabY = geometry.yForValue(
          activePoint.totalLiabilities,
          padTop,
          plotH,
        );
        canvas.drawCircle(
          Offset(x, assetY),
          3.6,
          Paint()..color = positiveColor,
        );
        canvas.drawCircle(Offset(x, assetY), 3.6, ringPaint);
        canvas.drawCircle(
          Offset(x, liabY),
          3.6,
          Paint()..color = negativeColor,
        );
        canvas.drawCircle(Offset(x, liabY), 3.6, ringPaint);
      }
    }

    // Active / latest marker with subtle halo.
    canvas.drawCircle(
      Offset(x, netY),
      inspecting ? 9.5 : 6.5,
      Paint()..color = trendColor.withValues(alpha: 0.22),
    );
    canvas.drawCircle(Offset(x, netY), 4.2, Paint()..color = trendColor);
    canvas.drawCircle(
      Offset(x, netY),
      4.2,
      Paint()
        ..color = surfaceColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
  }

  @override
  bool shouldRepaint(_TrendOverlayPainter oldDelegate) =>
      oldDelegate.activeIndex != activeIndex ||
      oldDelegate.inspecting != inspecting ||
      oldDelegate.showBreakdownSeries != showBreakdownSeries ||
      oldDelegate.trendColor != trendColor ||
      oldDelegate.positiveColor != positiveColor ||
      oldDelegate.negativeColor != negativeColor ||
      oldDelegate.surfaceColor != surfaceColor ||
      oldDelegate.padLeft != padLeft ||
      oldDelegate.padRight != padRight ||
      oldDelegate.padTop != padTop ||
      oldDelegate.padBottom != padBottom ||
      !identical(oldDelegate.geometry, geometry);
}

class _SparklinePainter extends CustomPainter {
  const _SparklinePainter({
    required this.points,
    required this.lineColor,
    required this.gridColor,
    this.drawProgress = 1.0,
  });

  final List<TrendPoint> points;
  final Color lineColor;
  final Color gridColor;
  final double drawProgress;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) {
      final double y = size.height * 0.56;
      _drawDashedHorizontalLine(
        canvas,
        startX: 2,
        endX: size.width - 10,
        y: y,
        paint: Paint()
          ..color = gridColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
        dash: 2,
        gap: 3,
      );
      canvas.drawCircle(
        Offset(size.width - 5, y),
        2.8,
        Paint()..color = lineColor,
      );
      return;
    }

    final DateTime firstDate = points.first.date;
    final int spanDays = math.max(
      1,
      PortfolioSnapshotEntity.calendarDaysBetween(firstDate, points.last.date),
    );
    double minVal = points.first.netWorth;
    double maxVal = points.first.netWorth;
    for (final TrendPoint p in points) {
      if (p.netWorth < minVal) minVal = p.netWorth;
      if (p.netWorth > maxVal) maxVal = p.netWorth;
    }
    if ((maxVal - minVal).abs() < 1) {
      minVal -= 100;
      maxVal += 100;
    }
    final double usableW = math.max(1, size.width - 6);
    final double usableH = math.max(1, size.height - 5);
    final List<({double x, double y})> coords = <({double x, double y})>[
      for (final TrendPoint p in points)
        (
          x:
              2 +
              (PortfolioSnapshotEntity.calendarDaysBetween(firstDate, p.date) /
                      spanDays) *
                  usableW,
          y:
              (size.height - 2.5) -
              ((p.netWorth - minVal) / (maxVal - minVal)) * usableH,
        ),
    ];

    final Path line = _buildMonotonePath(coords);
    final double clampedDraw = drawProgress.clamp(0.0, 1.0);
    Path drawnLine = line;
    if (clampedDraw < 0.999) {
      drawnLine = Path();
      for (final PathMetric metric in line.computeMetrics()) {
        drawnLine.addPath(
          metric.extractPath(0, metric.length * clampedDraw),
          Offset.zero,
        );
      }
    }
    canvas.drawPath(
      drawnLine,
      Paint()
        ..color = lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    if (clampedDraw > 0.85) {
      final double dotAlpha = ((clampedDraw - 0.85) / 0.15).clamp(0.0, 1.0);
      canvas.drawCircle(
        Offset(coords.last.x, coords.last.y),
        2.0,
        Paint()..color = lineColor.withValues(alpha: dotAlpha),
      );
    }
  }

  @override
  bool shouldRepaint(_SparklinePainter oldDelegate) =>
      oldDelegate.lineColor != lineColor ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.drawProgress != drawProgress ||
      !listEquals(oldDelegate.points, points);
}

class _InitialDotPainter extends CustomPainter {
  const _InitialDotPainter({
    required this.hasPoint,
    required this.dotColor,
    required this.surfaceColor,
    required this.lineColor,
  });

  final bool hasPoint;
  final Color dotColor;
  final Color surfaceColor;
  final Color lineColor;

  @override
  void paint(Canvas canvas, Size size) {
    final double y = size.height * 0.55;
    final double dotX = hasPoint ? size.width - 24 : size.width / 2;
    _drawDashedHorizontalLine(
      canvas,
      startX: 12,
      endX: hasPoint ? dotX - 8 : size.width - 12,
      y: y,
      paint: Paint()
        ..color = lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
      dash: 4,
      gap: 5,
    );
    if (hasPoint) {
      canvas.drawCircle(
        Offset(dotX, y),
        10,
        Paint()..color = dotColor.withValues(alpha: 0.20),
      );
      canvas.drawCircle(Offset(dotX, y), 4.5, Paint()..color = dotColor);
      canvas.drawCircle(
        Offset(dotX, y),
        4.5,
        Paint()
          ..color = surfaceColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    } else {
      canvas.drawCircle(Offset(dotX, y), 4, Paint()..color = lineColor);
    }
  }

  @override
  bool shouldRepaint(_InitialDotPainter oldDelegate) =>
      oldDelegate.hasPoint != hasPoint ||
      oldDelegate.dotColor != dotColor ||
      oldDelegate.surfaceColor != surfaceColor ||
      oldDelegate.lineColor != lineColor;
}
