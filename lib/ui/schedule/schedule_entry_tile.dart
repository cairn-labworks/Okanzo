import 'package:flutter/material.dart';

import '../../domain/model/asset_type.dart';
import '../../domain/model/holding_schedule.dart';
import '../../domain/model/liability_type.dart';
import '../../l10n/app_localizations.dart';
import '../../util/currency_util.dart';
import '../asset/asset_form_state.dart' show formatInput;
import '../theme/theme.dart';

/// Compact rounded inset tile placed at the bottom of Asset/Liability editors
/// (Option 2: Builder Sheet) to keep the default holding form short and clean.
class ScheduleEntryTile extends StatelessWidget {
  const ScheduleEntryTile({
    required this.isAsset,
    this.assetType,
    this.liabilityType,
    required this.currency,
    this.schedule,
    this.valuation,
    required this.onTap,
    super.key,
  });

  final bool isAsset;
  final AssetType? assetType;
  final LiabilityType? liabilityType;
  final String currency;
  final HoldingSchedule? schedule;
  final ScheduleValuation? valuation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final FinanceColors finance = FinanceColors.of(context);
    final bool configured = schedule != null;
    final Color tone = isAsset ? colors.primary : finance.negative;
    final (String title, String emptySubtitle, IconData iconData) = _copy(
      context,
    );
    final String subtitle = configured
        ? _summarySubtitle(context)
        : emptySubtitle;

    final Color bg = configured
        ? (isAsset
              ? Color.lerp(
                  colors.surfaceContainerLow,
                  colors.primaryContainer,
                  0.42,
                )!
              : Color.lerp(
                  colors.surfaceContainerLow,
                  finance.negative.withValues(alpha: 0.16),
                  0.5,
                )!)
        : colors.surfaceContainerLow;
    final Color borderColor = configured
        ? tone.withValues(alpha: 0.45)
        : colors.outlineVariant;

    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: borderColor),
        ),
        child: InkWell(
          key: const ValueKey<String>('schedule-entry-tile'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: configured
                        ? tone.withValues(alpha: 0.15)
                        : colors.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  alignment: Alignment.center,
                  child: Icon(iconData, size: 19, color: tone),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        configured
                            ? title
                            : '$title (${'optional'.tr(context)})',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colors.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: valuation?.hasError == true
                              ? colors.error
                              : colors.onSurfaceVariant,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      (configured ? 'Edit' : 'Add').tr(context),
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: tone,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(Icons.chevron_right, size: 18, color: tone),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  (String, String, IconData) _copy(BuildContext context) {
    if (isAsset && assetType == AssetType.bankDeposit) {
      return (
        'Growth & interest'.tr(context),
        'Track FD interest or a recurring deposit'.tr(context),
        Icons.autorenew,
      );
    }
    if (isAsset &&
        (assetType == AssetType.stock || assetType == AssetType.mutualFund)) {
      return (
        'SIP schedule'.tr(context),
        'Accumulate periodic investments using market prices'.tr(context),
        Icons.repeat,
      );
    }
    return (
      'EMI repayment schedule'.tr(context),
      'Decrease balance over time from EMI & tenure'.tr(context),
      Icons.schedule_outlined,
    );
  }

  String _summarySubtitle(BuildContext context) {
    final HoldingSchedule? active = schedule;
    final ScheduleValuation? ev = valuation;
    if (active == null) return '';
    if (ev == null) return active.type.storageName;
    if (ev.hasError) return ev.errorMessage!.tr(context);

    switch (active.type) {
      case ScheduleType.fixedDeposit:
        final String rate = '${formatInput(ev.annualRatePercent ?? 0)}% p.a.';
        if (ev.isCompleted) return 'FD · $rate · ${'Matured'.tr(context)}';
        return 'FD · $rate · +${CurrencyUtil.format(ev.interestOrGain, currency)}';
      case ScheduleType.recurringDeposit:
        final String progress = ev.totalCount != null
            ? '${ev.completedCount}/${ev.totalCount}'
            : '${ev.completedCount}';
        return 'RD · $progress · +${CurrencyUtil.format(ev.interestOrGain, currency)}';
      case ScheduleType.sip:
        final String contrib =
            '${CurrencyUtil.format(active.contributionAmount ?? 0, currency)}${active.frequency.shortSuffix}';
        if (ev.sipMarketValue != null && ev.gainPercent != null) {
          final String sign = ev.interestOrGain >= 0 ? '+' : '';
          return 'SIP · $contrib · $sign${ev.gainPercent!.toStringAsFixed(1)}%';
        }
        return 'SIP · $contrib · ${ev.completedCount} ${'cycles'.tr(context)}';
      case ScheduleType.loanEmi:
        if (ev.isCompleted) return 'EMI · ${'Paid off'.tr(context)}';
        final String emiText = CurrencyUtil.format(
          ev.monthlyEmi ?? 0,
          currency,
        );
        return 'EMI · $emiText/mo · ${ev.remainingCount ?? 0} ${'mo left'.tr(context)}';
    }
  }
}
