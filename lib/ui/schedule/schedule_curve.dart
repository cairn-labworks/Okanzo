import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../domain/model/holding_schedule.dart';
import '../../domain/model/net_worth_trend.dart';
import '../../l10n/app_localizations.dart';
import '../theme/theme.dart';
import 'schedule_copy.dart' show scheduleDate;

/// How a schedule grows or shrinks its value, with [today] marked. The facts
/// are in the figures beside it, so screen readers only hear the two ends.
class ScheduleCurve extends StatelessWidget {
  const ScheduleCurve({
    required this.schedule,
    required this.valuation,
    required this.today,
    super.key,
  });

  final HoldingSchedule schedule;

  /// Evaluated as of [today], including its curve.
  final ScheduleValuation valuation;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FinanceColors finance = FinanceColors.of(context);
    final Locale locale = Localizations.localeOf(context);
    final TextStyle? style = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final bool sip = schedule.type == ScheduleType.sip;
    // A SIP is drawn from its first counted installment up to today.
    final String start = sip
        ? ScheduleCalculator.countedSipInstallments(schedule, asOf: today).first
        : schedule.startDate;
    final String? end = valuation.endDate;
    final String endLabel = sip
        ? 'Today'.tr(context)
        : end == null
        ? 'In 1 year'.tr(context)
        : scheduleDate(end, locale);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          height: 74,
          child: CustomPaint(
            painter: _CurvePainter(
              points: valuation.curvePoints,
              todayFraction: valuation.todayFraction,
              color: schedule.type == ScheduleType.loanEmi
                  ? finance.negative
                  : finance.trendLine,
              background: theme.colorScheme.surfaceContainerLow,
              mirrored: Directionality.of(context) == TextDirection.rtl,
            ),
          ),
        ),
        const SizedBox(height: 4),
        MergeSemantics(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Flexible(child: Text(scheduleDate(start, locale), style: style)),
              const SizedBox(width: 8),
              Flexible(
                child: Text(endLabel, textAlign: TextAlign.end, style: style),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CurvePainter extends CustomPainter {
  const _CurvePainter({
    required this.points,
    required this.todayFraction,
    required this.color,
    required this.background,
    required this.mirrored,
  });

  final List<CurvePoint> points;
  final double todayFraction;
  final Color color;
  final Color background;
  final bool mirrored;

  /// Room for the halo around today at either end.
  static const double _inset = 8;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final double width = size.width - _inset * 2;
    final double height = size.height - _inset * 2;
    final double floor = size.height - _inset;
    final double highest = points.fold(
      1,
      (double highest, CurvePoint point) => math.max(highest, point.value),
    );
    final List<({double x, double y})> spots = <({double x, double y})>[
      for (final CurvePoint point in points)
        (
          x: _inset + point.fraction * width,
          y: floor - point.value / highest * height,
        ),
    ];
    final List<CubicCurveSegment> segments = computeMonotoneCubicSegments(
      spots,
    );
    // The smoothing needs x to increase, so it is only flipped when drawing.
    double across(double x) => mirrored ? size.width - x : x;

    final Path line = Path()..moveTo(across(spots.first.x), spots.first.y);
    for (final CubicCurveSegment s in segments) {
      line.cubicTo(
        across(s.c1x),
        s.c1y,
        across(s.c2x),
        s.c2y,
        across(s.x2),
        s.y2,
      );
    }
    canvas.drawPath(
      Path.from(line)
        ..lineTo(across(spots.last.x), floor)
        ..lineTo(across(spots.first.x), floor)
        ..close(),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            color.withValues(alpha: 0.22),
            color.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromLTRB(0, _inset, size.width, floor)),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.1
        ..strokeCap = StrokeCap.round,
    );

    final double x = _inset + todayFraction.clamp(0.0, 1.0) * width;
    final Offset today = Offset(across(x), _heightAt(x, spots, segments));
    final Paint dashes = Paint()
      ..color = color.withValues(alpha: 0.55)
      ..strokeWidth = 1;
    for (double y = _inset; y < floor; y += 6) {
      canvas.drawLine(
        Offset(today.dx, y),
        Offset(today.dx, math.min(y + 3, floor)),
        dashes,
      );
    }
    canvas
      ..drawCircle(today, 7, Paint()..color = color.withValues(alpha: 0.2))
      ..drawCircle(today, 4.5, Paint()..color = background)
      ..drawCircle(today, 3, Paint()..color = color);
  }

  /// Where the drawn line is at [x]. The control points divide each segment in
  /// equal thirds, so x moves along at the pace of the curve's own parameter.
  static double _heightAt(
    double x,
    List<({double x, double y})> spots,
    List<CubicCurveSegment> segments,
  ) {
    int i = 0;
    while (i < segments.length - 1 && segments[i].x2 < x) {
      i++;
    }
    final CubicCurveSegment s = segments[i];
    final double t = (x - spots[i].x) / (s.x2 - spots[i].x);
    final double u = 1 - t;
    return u * u * u * spots[i].y +
        3 * u * u * t * s.c1y +
        3 * u * t * t * s.c2y +
        t * t * t * s.y2;
  }

  @override
  bool shouldRepaint(_CurvePainter old) =>
      old.points != points ||
      old.todayFraction != todayFraction ||
      old.color != color ||
      old.background != background ||
      old.mirrored != mirrored;
}
