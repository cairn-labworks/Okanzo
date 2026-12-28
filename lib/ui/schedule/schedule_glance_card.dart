import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../data/local/entity/asset_entity.dart';
import '../../data/local/entity/liability_entity.dart';
import '../../domain/model/holding_schedule.dart';
import '../../l10n/app_localizations.dart';
import '../../util/currency_util.dart';
import '../asset/asset_form_state.dart' show formatInput;
import '../theme/theme.dart';
import 'schedule_figure_grid.dart';

/// Calm rounded inset card shown inside [HoldingGlanceDialog] for any holding
/// with an active FD, RD, SIP, or Loan EMI schedule.
class ScheduleGlanceCard extends StatelessWidget {
  const ScheduleGlanceCard({
    this.asset,
    this.liability,
    required this.hideBalances,
    this.onReconcileSip,
    super.key,
  }) : assert((asset == null) != (liability == null));

  final AssetEntity? asset;
  final LiabilityEntity? liability;
  final bool hideBalances;
  final VoidCallback? onReconcileSip;

  @override
  Widget build(BuildContext context) {
    final HoldingSchedule? schedule = asset?.schedule ?? liability?.schedule;
    final ScheduleValuation? ev =
        asset?.evaluateSchedule() ?? liability?.evaluateSchedule();
    if (schedule == null || ev == null || ev.hasError) {
      return const SizedBox.shrink();
    }

    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final FinanceColors finance = FinanceColors.of(context);
    final bool isLiability = liability != null;
    final Color accent = isLiability ? finance.negative : colors.primary;
    final String currency = asset?.currency ?? liability!.currency;
    final String locale = Localizations.localeOf(context).toLanguageTag();

    String fmtMoney(double v) => hideBalances
        ? CurrencyUtil.maskShort
        : CurrencyUtil.format(v, currency);
    String fmtDate(String? iso) {
      final DateTime? parsed = parseIsoDate(iso);
      if (parsed == null) return '—';
      return DateFormat.yMMMd(locale)
          .format(DateTime(parsed.year, parsed.month, parsed.day));
    }

    final String title;
    final String statusChip;
    final List<(String, String, Color?)> metrics;
    String? startLabel;
    String? endLabel;
    String? footNote;

    switch (schedule.type) {
      case ScheduleType.fixedDeposit:
        title = 'Fixed deposit interest'.tr(context);
        statusChip = ev.isCompleted
            ? 'Matured'.tr(context)
            : ev.isUpcoming
            ? 'Upcoming'.tr(context)
            : '${formatInput(ev.annualRatePercent ?? 0)}% p.a.';
        metrics = <(String, String, Color?)>[
          ('Principal'.tr(context), fmtMoney(ev.principalOrInvested), null),
          (
            'Interest accrued'.tr(context),
            hideBalances
                ? CurrencyUtil.maskShort
                : '+${fmtMoney(ev.interestOrGain)}',
            finance.positive,
          ),
          (
            'Compounding'.tr(context),
            schedule.compounding.label.tr(context),
            null,
          ),
          (
            ev.maturityOrPayoffDate != null
                ? '${'Matures'.tr(context)} ${fmtDate(ev.maturityOrPayoffDate)}'
                : 'Deposit date'.tr(context),
            ev.maturityOrPayoffDate != null
                ? fmtMoney(ev.maturityValue ?? ev.currentValue)
                : fmtDate(schedule.startDate),
            null,
          ),
        ];
        startLabel = fmtDate(schedule.startDate);
        endLabel = ev.maturityOrPayoffDate != null
            ? fmtDate(ev.maturityOrPayoffDate)
            : 'Open-ended'.tr(context);
        if (ev.isCompleted && ev.maturityOrPayoffDate != null) {
          footNote = 'Matured on {date}. Edit to renew or record withdrawal.'
              .tr(context)
              .replaceAll('{date}', fmtDate(ev.maturityOrPayoffDate));
        }
      case ScheduleType.recurringDeposit:
        title = 'Recurring deposit'.tr(context);
        statusChip = ev.isCompleted
            ? 'Matured'.tr(context)
            : ev.totalCount != null
            ? '${ev.completedCount}/${ev.totalCount}'
            : '${ev.completedCount}';
        metrics = <(String, String, Color?)>[
          (
            'Installment'.tr(context),
            hideBalances
                ? CurrencyUtil.maskShort
                : '${CurrencyUtil.format(asset?.manualValue ?? 0, currency)}${schedule.frequency.shortSuffix}',
            null,
          ),
          (
            'Deposited so far'.tr(context),
            fmtMoney(ev.principalOrInvested),
            null,
          ),
          (
            'Interest accrued'.tr(context),
            hideBalances
                ? CurrencyUtil.maskShort
                : '+${fmtMoney(ev.interestOrGain)}',
            finance.positive,
          ),
          (
            ev.maturityOrPayoffDate != null
                ? '${'Matures'.tr(context)} ${fmtDate(ev.maturityOrPayoffDate)}'
                : 'Next deposit'.tr(context),
            ev.maturityValue != null
                ? fmtMoney(ev.maturityValue!)
                : fmtDate(ev.nextEventDate),
            null,
          ),
        ];
        startLabel = fmtDate(schedule.startDate);
        endLabel = ev.maturityOrPayoffDate != null
            ? fmtDate(ev.maturityOrPayoffDate)
            : 'Ongoing'.tr(context);
        if (ev.isCompleted && ev.maturityOrPayoffDate != null) {
          footNote = 'Matured on {date}. Edit to renew or record withdrawal.'
              .tr(context)
              .replaceAll('{date}', fmtDate(ev.maturityOrPayoffDate));
        }
      case ScheduleType.sip:
        title = 'Systematic Investment Plan (SIP)'.tr(context);
        statusChip = ev.isCompleted
            ? 'Completed'.tr(context)
            : hideBalances
            ? 'SIP'.tr(context)
            : '${CurrencyUtil.format(schedule.contributionAmount ?? 0, currency)}${schedule.frequency.shortSuffix}';
        final bool hasMarket = ev.sipMarketValue != null;
        final double gain = ev.interestOrGain;
        final String sign = gain >= 0 ? '+' : '-';
        final String pct = ev.gainPercent != null
            ? ' ($sign${ev.gainPercent!.abs().toStringAsFixed(1)}%)'
            : '';
        metrics = <(String, String, Color?)>[
          (
            'SIP invested'.tr(context),
            hideBalances
                ? CurrencyUtil.maskShort
                : '${CurrencyUtil.format(ev.principalOrInvested, currency)} (${ev.completedCount})',
            null,
          ),
          (
            'SIP market value'.tr(context),
            hasMarket ? fmtMoney(ev.sipMarketValue!) : 'Pending'.tr(context),
            null,
          ),
          (
            'SIP gain / loss'.tr(context),
            !hasMarket
                ? '—'
                : hideBalances
                ? (ev.gainPercent != null
                      ? '$sign${ev.gainPercent!.abs().toStringAsFixed(1)}%'
                      : CurrencyUtil.maskShort)
                : '$sign${CurrencyUtil.format(gain.abs(), currency)}$pct',
            hasMarket
                ? (gain >= 0 ? finance.positive : finance.negative)
                : null,
          ),
          (
            'Units & avg buy'.tr(context),
            hideBalances
                ? CurrencyUtil.maskShort
                : '+${ev.sipUnits.toStringAsFixed(2)}${ev.averageBuyPrice != null ? ' · ${CurrencyUtil.format(ev.averageBuyPrice!, currency)}' : ''}',
            null,
          ),
        ];
        startLabel = fmtDate(schedule.startDate);
        endLabel = ev.totalCount != null
            ? '${ev.totalCount} ${'cycles'.tr(context)}'
            : 'Ongoing'.tr(context);
        if (ev.isCompleted) {
          footNote = 'SIP schedule completed.'.tr(context);
        } else if (ev.isUpcoming || ev.completedCount == 0) {
          footNote = ev.nextEventDate != null
              ? 'First SIP scheduled for {date}.'
                    .tr(context)
                    .replaceAll('{date}', fmtDate(ev.nextEventDate))
              : null;
        } else if (ev.usesHistoricalSipPricing) {
          footNote = ev.nextEventDate != null
              ? 'Valued using historical cycle-date close prices · Next SIP: {date}'
                    .tr(context)
                    .replaceAll('{date}', fmtDate(ev.nextEventDate))
              : 'Valued using historical cycle-date close prices.'.tr(context);
        } else {
          footNote =
              'Refresh prices online to update historical cycle-date closes.'
                  .tr(context);
        }
      case ScheduleType.loanEmi:
        title = 'EMI repayment schedule'.tr(context);
        statusChip = ev.isCompleted
            ? 'Paid off'.tr(context)
            : '${ev.remainingCount ?? 0} ${'mo left'.tr(context)}';
        metrics = <(String, String, Color?)>[
          ('Monthly EMI'.tr(context), fmtMoney(ev.monthlyEmi ?? 0), null),
          (
            'Implied rate'.tr(context),
            '${(ev.annualRatePercent ?? 0).toStringAsFixed(2)}% p.a.',
            null,
          ),
          (
            'Principal paid down'.tr(context),
            hideBalances
                ? CurrencyUtil.maskShort
                : '↓ ${CurrencyUtil.format(ev.principalPaid, currency)}',
            finance.positive,
          ),
          (
            'Next EMI split'.tr(context),
            ev.isCompleted
                ? 'Loan cleared'.tr(context)
                : hideBalances
                ? CurrencyUtil.maskShort
                : '${CurrencyUtil.format(ev.nextPrincipal, currency)} ${'prin'.tr(context)} · ${CurrencyUtil.format(ev.nextInterest, currency)} ${'int'.tr(context)}',
            null,
          ),
        ];
        startLabel =
            '${'Start'.tr(context)} · ${fmtMoney(ev.principalOrInvested)}';
        endLabel =
            '${'Payoff'.tr(context)} · ${fmtDate(ev.maturityOrPayoffDate)}';
        if (ev.isCompleted && ev.maturityOrPayoffDate != null) {
          footNote = 'Loan balance reached zero on {date}.'
              .tr(context)
              .replaceAll('{date}', fmtDate(ev.maturityOrPayoffDate));
        }
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DecoratedBox(
        key: const ValueKey<String>('holding-schedule-glance-card'),
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isLiability
                ? Color.lerp(colors.outlineVariant, finance.negative, 0.28)!
                : colors.outlineVariant,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: ev.isCompleted
                          ? finance.positive.withValues(alpha: 0.16)
                          : accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      child: Text(
                        statusChip,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: ev.isCompleted ? finance.positive : accent,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (ev.progress != null) ...<Widget>[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: ColoredBox(
                    color: colors.surfaceContainerHigh,
                    child: SizedBox(
                      height: 6,
                      child: FractionallySizedBox(
                        alignment: AlignmentDirectional.centerStart,
                        widthFactor: ev.progress!.clamp(0.0, 1.0),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: accent,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        startLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        '${(ev.progress! * 100).round()}%',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ),
                    Flexible(
                      child: Text(
                        endLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Divider(height: 1, color: colors.outlineVariant),
              const SizedBox(height: 10),
              ScheduleFigureGrid(metrics: metrics),
              if (footNote != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  footNote,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontSize: 11.5,
                    height: 1.4,
                  ),
                ),
              ],
              if (schedule.type == ScheduleType.sip &&
                  onReconcileSip != null &&
                  !hideBalances) ...<Widget>[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  key: const ValueKey<String>('reconcile-sip-units-button'),
                  onPressed: onReconcileSip,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 44),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                    ),
                  ),
                  icon: const Icon(Icons.fact_check_outlined, size: 17),
                  label: Text('Reconcile units with broker'.tr(context)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
