import 'package:flutter/material.dart';

import '../../domain/model/holding_schedule.dart' show ScheduleType;
import '../components/form_components.dart' show usesLargeText;
import '../theme/theme.dart';
import 'schedule_copy.dart';

/// The box that holds the facts about a schedule, with a hint of red for a loan.
BoxDecoration scheduleBox(BuildContext context, ScheduleType type) {
  final ColorScheme colors = Theme.of(context).colorScheme;
  return BoxDecoration(
    color: colors.surfaceContainerLow,
    borderRadius: BorderRadius.circular(16),
    border: Border.all(
      color: type == ScheduleType.loanEmi
          ? Color.lerp(
              colors.outlineVariant,
              FinanceColors.of(context).negative,
              0.28,
            )!
          : colors.outlineVariant,
    ),
  );
}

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
        usesLargeText(context) || MediaQuery.sizeOf(context).width < 320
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
