import 'dart:math' as math;

import 'package:flutter/foundation.dart' show immutable, listEquals;

import '../../data/local/entity/portfolio_snapshot_entity.dart';
import '../../data/repository/currency_converter.dart';

/// Timeframe windows available on the net-worth trend chart.
enum TrendRange {
  oneMonth('1M', 30),
  threeMonths('3M', 90),
  sixMonths('6M', 180),
  oneYear('1Y', 365),
  all('All', null);

  const TrendRange(this.label, this.days);

  final String label;

  /// Number of trailing calendar days included in the window, or null for all.
  final int? days;
}

/// Direction of change between two trend snapshots.
enum TrendDirection { up, down, flat }

/// A single historical snapshot converted into the active display currency.
@immutable
class TrendPoint {
  const TrendPoint({
    required this.snapshotDate,
    required this.date,
    required this.totalAssets,
    required this.totalLiabilities,
    required this.netWorth,
    required this.sourceCurrency,
    required this.isConverted,
    required this.isConversionApproximate,
    required this.updatedAt,
  });

  final String snapshotDate;
  final DateTime date;
  final double totalAssets;
  final double totalLiabilities;
  final double netWorth;
  final String sourceCurrency;
  final bool isConverted;
  final bool isConversionApproximate;
  final int updatedAt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TrendPoint &&
          other.snapshotDate == snapshotDate &&
          other.totalAssets == totalAssets &&
          other.totalLiabilities == totalLiabilities &&
          other.netWorth == netWorth &&
          other.sourceCurrency == sourceCurrency &&
          other.isConverted == isConverted &&
          other.isConversionApproximate == isConversionApproximate;

  @override
  int get hashCode => Object.hash(
    snapshotDate,
    totalAssets,
    totalLiabilities,
    netWorth,
    sourceCurrency,
    isConverted,
    isConversionApproximate,
  );
}

/// Change in net worth from the range's starting snapshot to a target snapshot.
@immutable
class TrendDelta {
  const TrendDelta({
    required this.amountChange,
    required this.percentChange,
    required this.startValue,
    required this.direction,
  });

  final double amountChange;

  /// Percentage change relative to [startValue], or null when [startValue] is
  /// zero or negative (where dividing by a non-positive denominator is misleading).
  final double? percentChange;
  final double startValue;
  final TrendDirection direction;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TrendDelta &&
          other.amountChange == amountChange &&
          other.percentChange == percentChange &&
          other.startValue == startValue &&
          other.direction == direction;

  @override
  int get hashCode =>
      Object.hash(amountChange, percentChange, startValue, direction);
}

/// Prepared trend dataset for a portfolio, display currency, and [TrendRange].
@immutable
class TrendSeries {
  const TrendSeries({
    required this.range,
    required this.displayCurrency,
    required this.allPoints,
    required this.visiblePoints,
    required this.totalSpanDays,
    required this.isShorterThanRange,
    required this.hasConvertedPoints,
    required this.hasApproximateConversions,
  });

  factory TrendSeries.empty({
    required String displayCurrency,
    TrendRange range = TrendRange.threeMonths,
  }) => TrendSeries(
    range: range,
    displayCurrency: displayCurrency,
    allPoints: const <TrendPoint>[],
    visiblePoints: const <TrendPoint>[],
    totalSpanDays: 0,
    isShorterThanRange: false,
    hasConvertedPoints: false,
    hasApproximateConversions: false,
  );

  final TrendRange range;
  final String displayCurrency;
  final List<TrendPoint> allPoints;
  final List<TrendPoint> visiblePoints;
  final int totalSpanDays;
  final bool isShorterThanRange;
  final bool hasConvertedPoints;
  final bool hasApproximateConversions;

  bool get isEmpty => allPoints.isEmpty;

  bool get isSingleSnapshot => allPoints.length == 1;

  bool get hasCurve => visiblePoints.length >= 2;

  TrendPoint? get latestPoint => visiblePoints.isNotEmpty
      ? visiblePoints.last
      : (allPoints.isNotEmpty ? allPoints.last : null);

  /// Computes the delta from the start of [visiblePoints] to [point].
  TrendDelta? deltaFor(TrendPoint point) {
    if (!hasCurve) return null;
    final double start = visiblePoints.first.netWorth;
    final double diff = point.netWorth - start;
    final bool flat = diff.abs() < 0.5;
    final TrendDirection direction = flat
        ? TrendDirection.flat
        : diff > 0
        ? TrendDirection.up
        : TrendDirection.down;
    final double? pct = start > 0.5 ? (diff / start) * 100.0 : null;
    return TrendDelta(
      amountChange: diff,
      percentChange: pct,
      startValue: start,
      direction: direction,
    );
  }

  TrendDelta? get overallDelta =>
      hasCurve ? deltaFor(visiblePoints.last) : null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TrendSeries &&
          other.range == range &&
          other.displayCurrency == displayCurrency &&
          other.totalSpanDays == totalSpanDays &&
          other.isShorterThanRange == isShorterThanRange &&
          other.hasConvertedPoints == hasConvertedPoints &&
          other.hasApproximateConversions == hasApproximateConversions &&
          listEquals(other.allPoints, allPoints) &&
          listEquals(other.visiblePoints, visiblePoints);

  @override
  int get hashCode => Object.hash(
    range,
    displayCurrency,
    totalSpanDays,
    isShorterThanRange,
    hasConvertedPoints,
    hasApproximateConversions,
    Object.hashAll(allPoints),
    Object.hashAll(visiblePoints),
  );
}

/// Converts raw [snapshots] into sorted [TrendPoint]s in [displayCurrency].
///
/// Separate from [sliceTrendSeries] so callers can cache converted points and
/// switch [TrendRange] windows without re-parsing dates or re-converting FX.
List<TrendPoint> convertTrendPoints({
  required List<PortfolioSnapshotEntity> snapshots,
  required String displayCurrency,
  required CurrencyConverter converter,
}) {
  if (snapshots.isEmpty) return const <TrendPoint>[];

  final List<TrendPoint> converted = <TrendPoint>[];
  bool alreadySorted = true;
  DateTime? previousDate;
  for (final PortfolioSnapshotEntity snap in snapshots) {
    final DateTime? parsed = PortfolioSnapshotEntity.parseLocalDay(
      snap.snapshotDate,
    );
    if (parsed == null ||
        !snap.totalAssets.isFinite ||
        !snap.totalLiabilities.isFinite ||
        !snap.netWorth.isFinite) {
      continue;
    }
    if (previousDate != null && parsed.isBefore(previousDate)) {
      alreadySorted = false;
    }
    previousDate = parsed;
    final bool isConverted = snap.baseCurrency != displayCurrency;
    final bool approximate =
        isConverted &&
        !converter.canConvertPair(snap.baseCurrency, displayCurrency);
    final double assets = converter.convert(
      snap.totalAssets,
      snap.baseCurrency,
      displayCurrency,
    );
    final double liabilities = converter.convert(
      snap.totalLiabilities,
      snap.baseCurrency,
      displayCurrency,
    );
    final double net = converter.convert(
      snap.netWorth,
      snap.baseCurrency,
      displayCurrency,
    );
    converted.add(
      TrendPoint(
        snapshotDate: snap.snapshotDate,
        date: parsed,
        totalAssets: assets,
        totalLiabilities: liabilities,
        netWorth: net,
        sourceCurrency: snap.baseCurrency,
        isConverted: isConverted,
        isConversionApproximate: approximate,
        updatedAt: snap.updatedAt,
      ),
    );
  }

  if (converted.isEmpty) return const <TrendPoint>[];
  if (!alreadySorted) {
    converted.sort((TrendPoint a, TrendPoint b) => a.date.compareTo(b.date));
  }
  return List<TrendPoint>.unmodifiable(converted);
}

/// Slices pre-converted, ascending-date [sortedPoints] for [range], keeping
/// one preceding anchor point when available so the rendered curve spans
/// smoothly across the window's leading edge.
TrendSeries sliceTrendSeries({
  required List<TrendPoint> sortedPoints,
  required String displayCurrency,
  required TrendRange range,
}) {
  if (sortedPoints.isEmpty) {
    return TrendSeries.empty(displayCurrency: displayCurrency, range: range);
  }

  final DateTime oldest = sortedPoints.first.date;
  final DateTime latest = sortedPoints.last.date;
  final int totalSpanDays = math.max(
    0,
    PortfolioSnapshotEntity.calendarDaysBetween(oldest, latest),
  );

  List<TrendPoint> visible;
  bool shorterThanRange = false;
  final int? windowDays = range.days;
  if (windowDays == null) {
    visible = sortedPoints;
  } else {
    final DateTime cutoff = PortfolioSnapshotEntity.addCalendarDays(
      latest,
      -windowDays,
    );
    // Binary search for the first point on or after [cutoff].
    int low = 0;
    int high = sortedPoints.length;
    while (low < high) {
      final int mid = (low + high) >> 1;
      if (sortedPoints[mid].date.isBefore(cutoff)) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    int startIndex = low < sortedPoints.length ? low : sortedPoints.length - 1;
    // Include one anchor snapshot immediately before cutoff when it is close
    // enough (at most 1 month before cutoff) so weekly/monthly history still
    // bridges the window boundary without stretching short ranges across years.
    final int maxAnchorLagDays = math.min(windowDays, 31);
    if (startIndex > 0 &&
        sortedPoints[startIndex].date.isAfter(cutoff) &&
        PortfolioSnapshotEntity.calendarDaysBetween(
              sortedPoints[startIndex - 1].date,
              cutoff,
            ) <=
            maxAnchorLagDays) {
      startIndex--;
    }
    visible = startIndex == 0
        ? sortedPoints
        : List<TrendPoint>.unmodifiable(sortedPoints.sublist(startIndex));
    shorterThanRange = totalSpanDays < windowDays - 2;
  }

  bool hasConvertedPoints = false;
  bool hasApproximate = false;
  for (final TrendPoint p in visible) {
    if (p.isConverted) hasConvertedPoints = true;
    if (p.isConversionApproximate) hasApproximate = true;
    if (hasConvertedPoints && hasApproximate) break;
  }

  return TrendSeries(
    range: range,
    displayCurrency: displayCurrency,
    allPoints: sortedPoints,
    visiblePoints: visible,
    totalSpanDays: totalSpanDays,
    isShorterThanRange: shorterThanRange,
    hasConvertedPoints: hasConvertedPoints,
    hasApproximateConversions: hasApproximate,
  );
}

/// Converts raw [snapshots] into [displayCurrency] using [converter] and slices
/// them for [range], keeping one preceding anchor point when available so the
/// rendered curve spans smoothly across the window's leading edge.
TrendSeries buildTrendSeries({
  required List<PortfolioSnapshotEntity> snapshots,
  required String displayCurrency,
  required CurrencyConverter converter,
  required TrendRange range,
}) => sliceTrendSeries(
  sortedPoints: convertTrendPoints(
    snapshots: snapshots,
    displayCurrency: displayCurrency,
    converter: converter,
  ),
  displayCurrency: displayCurrency,
  range: range,
);

/// A cubic Bézier segment `(c1x, c1y) -> (c2x, c2y) -> (x2, y2)` computed by
/// the Fritsch-Carlson monotone cubic Hermite spline solver (no overshoot).
@immutable
class CubicCurveSegment {
  const CubicCurveSegment({
    required this.c1x,
    required this.c1y,
    required this.c2x,
    required this.c2y,
    required this.x2,
    required this.y2,
  });

  final double c1x;
  final double c1y;
  final double c2x;
  final double c2y;
  final double x2;
  final double y2;
}

/// Computes monotone cubic Bézier segments through strictly-increasing-X points
/// `[(x, y), ...]`, guaranteeing smooth interpolation without ringing/overshoot.
List<CubicCurveSegment> computeMonotoneCubicSegments(
  List<({double x, double y})> points,
) {
  final int n = points.length;
  if (n < 2) return const <CubicCurveSegment>[];
  if (n == 2) {
    final ({double x, double y}) p0 = points[0];
    final ({double x, double y}) p1 = points[1];
    final double dx = (p1.x - p0.x) / 3.0;
    final double dy = (p1.y - p0.y) / 3.0;
    return <CubicCurveSegment>[
      CubicCurveSegment(
        c1x: p0.x + dx,
        c1y: p0.y + dy,
        c2x: p1.x - dx,
        c2y: p1.y - dy,
        x2: p1.x,
        y2: p1.y,
      ),
    ];
  }

  final List<double> dx = List<double>.filled(n - 1, 0);
  final List<double> dy = List<double>.filled(n - 1, 0);
  final List<double> secant = List<double>.filled(n - 1, 0);
  for (int i = 0; i < n - 1; i++) {
    dx[i] = math.max(0.001, points[i + 1].x - points[i].x);
    dy[i] = points[i + 1].y - points[i].y;
    secant[i] = dy[i] / dx[i];
  }

  final List<double> tangent = List<double>.filled(n, 0);
  tangent[0] = secant[0];
  tangent[n - 1] = secant[n - 2];
  for (int i = 1; i < n - 1; i++) {
    if (secant[i - 1] * secant[i] <= 0) {
      tangent[i] = 0;
    } else {
      final double w1 = 2 * dx[i] + dx[i - 1];
      final double w2 = dx[i] + 2 * dx[i - 1];
      tangent[i] = (w1 + w2) / (w1 / secant[i - 1] + w2 / secant[i]);
    }
  }

  for (int i = 0; i < n - 1; i++) {
    if (secant[i].abs() < 1e-6) {
      tangent[i] = 0;
      tangent[i + 1] = 0;
    } else {
      final double alpha = tangent[i] / secant[i];
      final double beta = tangent[i + 1] / secant[i];
      final double hypot = math.sqrt(alpha * alpha + beta * beta);
      if (hypot > 3.0) {
        final double scale = 3.0 / hypot;
        tangent[i] = scale * alpha * secant[i];
        tangent[i + 1] = scale * beta * secant[i];
      }
    }
  }

  final List<CubicCurveSegment> segments = <CubicCurveSegment>[];
  for (int i = 0; i < n - 1; i++) {
    final double step = dx[i] / 3.0;
    segments.add(
      CubicCurveSegment(
        c1x: points[i].x + step,
        c1y: points[i].y + tangent[i] * step,
        c2x: points[i + 1].x - step,
        c2y: points[i + 1].y - tangent[i + 1] * step,
        x2: points[i + 1].x,
        y2: points[i + 1].y,
      ),
    );
  }
  return segments;
}
