import 'package:flutter/material.dart';

import '../../domain/model/asset_type.dart';
import '../../domain/model/holding_schedule.dart';
import '../../l10n/app_localizations.dart';
import '../components/form_components.dart' show usesLargeText;
import '../theme/theme.dart';
import 'schedule_copy.dart';

/// Opens the schedule of a holding from its editor. It says what a schedule
/// would do until there is one, and sums it up from then on.
class ScheduleEntryTile extends StatelessWidget {
  const ScheduleEntryTile({
    this.assetType,
    required this.currency,
    this.schedule,
    this.valuation,
    required this.onTap,
    super.key,
  });

  /// Null for a loan or mortgage.
  final AssetType? assetType;
  final String currency;
  final HoldingSchedule? schedule;
  final ScheduleValuation? valuation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final HoldingSchedule? schedule = this.schedule;
    final ScheduleValuation? valuation = this.valuation;
    final bool active = schedule != null && valuation != null;
    final bool isAsset = assetType != null;
    final Color tone = isAsset
        ? colors.primary
        : FinanceColors.of(context).negative;
    final (String title, String offer, IconData icon) = !isAsset
        ? (
            'EMI repayment schedule',
            'Lower the balance with every EMI',
            Icons.schedule_outlined,
          )
        : assetType == AssetType.bankDeposit
        ? (
            'Deposit schedule',
            'Add interest or regular deposits automatically',
            Icons.autorenew,
          )
        : (
            'SIP schedule',
            'Invest a fixed amount at regular intervals',
            Icons.repeat,
          );

    final String action = (active ? 'Edit' : 'Add').tr(context);
    // Large text needs the whole width, so the arrow stands for the word.
    final bool largeText = usesLargeText(context);

    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: MergeSemantics(
        child: Semantics(
          button: true,
          child: Material(
            color: !active
                ? colors.surfaceContainerLow
                : isAsset
                ? Color.lerp(
                    colors.surfaceContainerLow,
                    colors.primaryContainer,
                    0.42,
                  )
                : Color.alphaBlend(
                    tone.withValues(alpha: 0.08),
                    colors.surfaceContainerLow,
                  ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: active
                    ? tone.withValues(alpha: 0.45)
                    : colors.outlineVariant,
              ),
            ),
            child: InkWell(
              key: const ValueKey<String>('schedule-entry-tile'),
              onTap: onTap,
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 13,
                ),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: active
                            ? tone.withValues(alpha: 0.15)
                            : colors.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      alignment: Alignment.center,
                      child: Icon(icon, size: 19, color: tone),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text.rich(
                            TextSpan(
                              text: title.tr(context),
                              children: <InlineSpan>[
                                if (!active)
                                  TextSpan(
                                    text: ' (${'optional'.tr(context)})',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w400,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: colors.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            active
                                ? scheduleSummary(
                                    valuation,
                                    schedule,
                                    currency,
                                    (String text) => text.tr(context),
                                  )
                                : offer.tr(context),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: !active || valuation.isIncomplete
                                  ? colors.onSurfaceVariant
                                  : valuation.hasError
                                  ? colors.error
                                  : colors.onSurface,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (!largeText) ...<Widget>[
                      Text(
                        action,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: tone,
                        ),
                      ),
                      const SizedBox(width: 2),
                    ],
                    Icon(
                      Icons.chevron_right,
                      size: 18,
                      color: tone,
                      semanticLabel: largeText ? action : null,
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
