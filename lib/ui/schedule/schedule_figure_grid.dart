import 'package:flutter/material.dart';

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
