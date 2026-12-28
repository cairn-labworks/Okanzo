import 'package:flutter/material.dart';

import '../../domain/model/holding_schedule.dart';
import '../../l10n/app_localizations.dart';
import '../theme/theme.dart';
import 'schedule_copy.dart';
import 'schedule_figure_grid.dart';

/// Where the schedule of a holding stands, inside the holding's details.
class ScheduleGlanceCard extends StatelessWidget {
  const ScheduleGlanceCard({
    required this.schedule,
    required this.valuation,
    required this.currency,
    required this.hideBalances,
    this.onCorrectUnits,
    super.key,
  });

  final HoldingSchedule schedule;
  final ScheduleValuation valuation;
  final String currency;
  final bool hideBalances;

  /// Lets the user correct the units of a SIP.
  final VoidCallback? onCorrectUnits;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final FinanceColors finance = FinanceColors.of(context);
    final bool isLoan = valuation.type == ScheduleType.loanEmi;
    final Color accent = isLoan ? finance.negative : colors.primary;
    final Color statusTone = valuation.isCompleted ? finance.positive : accent;
    final TextStyle? captionStyle = theme.textTheme.labelSmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    String localize(String text) => text.tr(context);
    String formatDate(String iso) =>
        scheduleDate(iso, Localizations.localeOf(context));

    final String title = localize(switch (valuation.type) {
      ScheduleType.fixedDeposit => 'Fixed deposit',
      ScheduleType.recurringDeposit => 'Recurring deposit',
      ScheduleType.sip => 'SIP',
      ScheduleType.loanEmi => 'EMI repayment schedule',
    });
    final String? endDate = valuation.endDate;
    // The bar sits between two dates, so it shows time passed. For a loan
    // [ScheduleValuation.progress] is the principal repaid, which lags behind.
    final double? progress = isLoan
        ? valuation.todayFraction
        : valuation.progress;
    final String? note = _note(localize, formatDate);
    final bool canCorrectUnits =
        valuation.type == ScheduleType.sip &&
        onCorrectUnits != null &&
        !hideBalances;

    return DecoratedBox(
      key: const ValueKey<String>('holding-schedule-glance-card'),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isLoan
              ? Color.lerp(colors.outlineVariant, finance.negative, 0.28)!
              : colors.outlineVariant,
        ),
      ),
      child: Padding(
        // The button brings its own space below its label.
        padding: EdgeInsets.fromLTRB(16, 14, 16, canCorrectUnits ? 2 : 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: <Widget>[
                Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: statusTone.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    child: Text(
                      _status(localize),
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: statusTone,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (endDate != null && progress != null) ...<Widget>[
              LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                borderRadius: BorderRadius.circular(999),
                color: accent,
                backgroundColor: colors.surfaceContainerHigh,
              ),
              const SizedBox(height: 5),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Flexible(
                    child: Text(
                      formatDate(schedule.startDate),
                      style: captionStyle,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      formatDate(endDate),
                      textAlign: TextAlign.end,
                      style: captionStyle,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Divider(height: 1, color: colors.outlineVariant),
              const SizedBox(height: 10),
            ],
            ScheduleFigures(
              scheduleFigures(
                valuation,
                schedule,
                currency: currency,
                details: true,
                hideBalances: hideBalances,
                formatDate: formatDate,
                localize: localize,
              ),
            ),
            if (note != null) ...<Widget>[
              const SizedBox(height: 10),
              Text(
                note,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
            ],
            if (canCorrectUnits)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const ValueKey<String>('correct-units-button'),
                  onPressed: onCorrectUnits,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: EdgeInsets.zero,
                    alignment: AlignmentDirectional.centerStart,
                  ),
                  child: Text(localize('Correct units')),
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _status(String Function(String) localize) {
    if (valuation.isCompleted) {
      return localize(switch (valuation.type) {
        ScheduleType.fixedDeposit || ScheduleType.recurringDeposit => 'Matured',
        ScheduleType.sip => 'Completed',
        ScheduleType.loanEmi => 'Paid off',
      });
    }
    if (valuation.isUpcoming) return localize('Upcoming');
    return switch (valuation.type) {
      ScheduleType.fixedDeposit => scheduleRate(
        valuation.annualRatePercent ?? 0,
        localize,
      ),
      ScheduleType.recurringDeposit => installmentsPaid(valuation, localize),
      ScheduleType.sip when hideBalances => localize(schedule.frequency.label),
      ScheduleType.sip => amountPer(
        schedule.contributionAmount ?? 0,
        currency,
        schedule.frequency,
        localize,
      ),
      ScheduleType.loanEmi => monthsLeft(
        valuation.remainingCount ?? 0,
        localize,
      ),
    };
  }

  String? _note(
    String Function(String) localize,
    String Function(String iso) formatDate,
  ) {
    if (valuation.type == ScheduleType.sip) {
      return valuation.hasEstimatedSipCycles && valuation.sipMarketValue != null
          ? localize(
              'Some installments use the latest price until their closing price is available.',
            )
          : null;
    }
    final String? endDate = valuation.endDate;
    if (!valuation.isCompleted || endDate == null) return null;
    return localize(
      valuation.type == ScheduleType.loanEmi
          ? 'Loan balance reached zero on {date}.'
          : 'Matured on {date}. Edit to renew or record withdrawal.',
    ).replaceAll('{date}', formatDate(endDate));
  }
}
