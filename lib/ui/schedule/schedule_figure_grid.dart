import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'schedule_copy.dart';

/// The facts about a schedule in two columns, or in one when text is large.
class ScheduleFigures extends StatelessWidget {
  const ScheduleFigures(this.figures, {super.key});

  final List<ScheduleFigure> figures;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final FinanceColors finance = FinanceColors.of(context);
    final int columns =
        MediaQuery.textScalerOf(context).scale(14) > 18 ||
            MediaQuery.sizeOf(context).width < 320
        ? 1
        : 2;

    Widget item(ScheduleFigure figure) => MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            figure.label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            figure.value,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: switch (figure.tone) {
                ScheduleTone.neutral => colors.onSurface,
                ScheduleTone.positive => finance.positive,
                ScheduleTone.negative => finance.negative,
              },
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int row = 0; row < figures.length; row += columns) ...<Widget>[
          if (row > 0) const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (int i = row; i < row + columns; i++) ...<Widget>[
                if (i > row) const SizedBox(width: 12),
                Expanded(
                  child: i < figures.length
                      ? item(figures[i])
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

class ScheduleFigureGrid extends StatelessWidget {
  const ScheduleFigureGrid({required this.metrics, super.key});

  final List<(String, String, Color?)> metrics;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool stack =
        MediaQuery.textScalerOf(context).scale(14) > 18 ||
        MediaQuery.sizeOf(context).width < 320;
    if (stack) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (int i = 0; i < metrics.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(height: 8),
            _metricItem(theme, colors, metrics[i]),
          ],
        ],
      );
    }
    final List<Widget> rows = <Widget>[];
    for (int i = 0; i < metrics.length; i += 2) {
      if (i > 0) rows.add(const SizedBox(height: 8));
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(child: _metricItem(theme, colors, metrics[i])),
            const SizedBox(width: 12),
            Expanded(
              child: i + 1 < metrics.length
                  ? _metricItem(theme, colors, metrics[i + 1])
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }

  Widget _metricItem(
    ThemeData theme,
    ColorScheme colors,
    (String, String, Color?) entry,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      Text(
        entry.$1,
        style: theme.textTheme.labelSmall?.copyWith(
          color: colors.onSurfaceVariant,
        ),
      ),
      const SizedBox(height: 2),
      Text(
        entry.$2,
        style: theme.textTheme.bodySmall?.copyWith(
          fontWeight: FontWeight.w600,
          color: entry.$3 ?? colors.onSurface,
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
        ),
      ),
    ],
  );
}
