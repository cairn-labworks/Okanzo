import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../data/local/entity/asset_entity.dart';
import '../../data/local/entity/liability_entity.dart';
import '../../data/local/entity/portfolio_entity.dart';
import '../../di/app_container.dart';
import '../../domain/model/asset_type.dart';
import '../../domain/model/holding_schedule.dart';
import '../../l10n/app_localizations.dart';
import '../../util/currency_util.dart';
import '../../util/relative_time.dart';
import '../home/category_groups.dart' show formatQuantity;
import '../schedule/schedule_copy.dart' show scheduleUnits;
import '../schedule/schedule_glance_card.dart';
import '../statistics/chart_format.dart';
import '../theme/theme.dart';
import '../theme/app_material.dart';
import '../theme/app_style.dart';
import '../theme/motion.dart';
import 'form_components.dart';

class HoldingGlanceDialog extends StatelessWidget {
  const HoldingGlanceDialog({
    this.asset,
    this.liability,
    this.portfolioName,
    required this.hideBalances,
    this.baseCurrency,
    this.convertedValue,
    this.isConversionApproximate = false,
    this.portfolioSectionTotal,
    this.isSectionTotalApproximate = false,
    this.asOf,
    this.status,
    this.notice,
    this.canClose = true,
    this.closeKey,
    required this.primaryLabel,
    this.primaryKey,
    required this.onPrimary,
    this.onCorrectUnits,
    this.actions = const <Widget>[],
    super.key,
  }) : assert((asset == null) != (liability == null));

  final AssetEntity? asset;
  final LiabilityEntity? liability;
  final String? portfolioName;
  final bool hideBalances;
  final String? baseCurrency;
  final double? convertedValue;
  final bool isConversionApproximate;
  final double? portfolioSectionTotal;
  final bool isSectionTotalApproximate;

  /// The day [convertedValue] and [portfolioSectionTotal] are for, so that the
  /// holding is evaluated on that day too. Defaults to today.
  final DateTime? asOf;
  final String? status;
  final Widget? notice;
  final bool canClose;
  final Key? closeKey;
  final String primaryLabel;
  final Key? primaryKey;
  final VoidCallback? onPrimary;
  final VoidCallback? onCorrectUnits;

  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final AssetEntity? asset = this.asset;
    final LiabilityEntity? liability = this.liability;
    final DateTime day = asOf ?? DateTime.now();
    final bool isAsset = asset != null;
    final int portfolioId = asset?.portfolioId ?? liability!.portfolioId;
    final String name = asset?.displayName ?? liability!.name;
    final String currency = asset?.currency ?? liability!.currency;
    final String typeLabel =
        (asset?.type.displayCategory.displayName ?? liability!.type.displayName)
            .tr(context);
    final String kindLabel = (isAsset ? 'Asset' : 'Liability').tr(context);
    final bool isPriced = asset?.isPriced ?? true;
    String money(double value) => hideBalances
        ? CurrencyUtil.maskShort
        : CurrencyUtil.format(value, currency);
    // A unit of a fund can cost so little that decimals matter.
    String price(double value) => hideBalances
        ? CurrencyUtil.maskShort
        : CurrencyUtil.formatRate(value, currency);
    String quantity(double value) =>
        hideBalances ? CurrencyUtil.maskShort : formatQuantity(value);
    final String headlineValue = !isPriced
        ? 'Price pending'.tr(context)
        : hideBalances
        ? CurrencyUtil.masked(currency)
        : CurrencyUtil.format(
            asset?.valueAt(day) ?? liability!.valueAt(day),
            currency,
          );

    final HoldingSchedule? schedule = asset?.schedule ?? liability?.schedule;
    final ScheduleValuation? evaluated =
        asset?.evaluateSchedule(asOf: day) ??
        liability?.evaluateSchedule(asOf: day);
    final ScheduleValuation? valuation = evaluated == null || evaluated.hasError
        ? null
        : evaluated;
    final bool isSip = valuation?.type == ScheduleType.sip;
    // Without a price nobody can tell yet how many units the SIP has bought.
    final ScheduleValuation? purchases =
        isSip && valuation!.completedCount > 0 && isPriced ? valuation : null;

    final List<(String, String)> detailRows = <(String, String)>[
      ('Type'.tr(context), typeLabel),
      ('Currency'.tr(context), currency),
      if (asset?.displayedMetal != null)
        ('Precious item'.tr(context), asset!.displayedMetal!.label.tr(context)),
      if (asset?.type == AssetType.metals && asset?.purity != null)
        ('Purity'.tr(context), asset!.purity!),
      if (isAsset && asset.symbol != null && asset.symbol!.trim().isNotEmpty)
        ('Ticker'.tr(context), asset.symbol!.trim()),
      if (isAsset && asset.type.isMarketLinked && asset.quantity != null)
        (
          'Quantity'.tr(context),
          hideBalances || purchases == null
              ? quantity(asset.quantity!)
              : purchases.existingUnits > 0
              ? '${scheduleUnits(purchases.totalUnits)} '
                    '(${scheduleUnits(purchases.existingUnits)} + '
                    '${scheduleUnits(purchases.sipUnits)} ${'SIP'.tr(context)})'
              : scheduleUnits(purchases.totalUnits),
        ),
      if (isAsset && asset.type.isMarketLinked)
        (
          'Last price'.tr(context),
          asset.lastPrice != null
              ? price(asset.lastPrice!)
              : 'Pending'.tr(context),
        ),
      if (purchases?.averageBuyPrice case final double averagePrice)
        ('Average SIP price'.tr(context), price(averagePrice)),
      if (isAsset &&
          (asset.type.valuationMode == ValuationMode.quantity ||
              asset.type == AssetType.metals && !asset.useTotalValue) &&
          asset.quantity != null)
        (
          'Weight'.tr(context),
          hideBalances
              ? CurrencyUtil.maskShort
              : '${formatQuantity(asset.quantity!)}${asset.type.unitLabel == null ? '' : ' ${asset.type.unitLabel}'}',
        ),
      if (isAsset &&
          asset.type != AssetType.metals &&
          asset.pricePerUnit != null)
        (
          'Price per {unit}'
              .tr(context)
              .replaceAll('{unit}', asset.type.unitLabel ?? 'unit'),
          money(asset.pricePerUnit!),
        ),
      if (isAsset && asset.type == AssetType.metals && !asset.useTotalValue)
        (
          'Price per gram'.tr(context),
          !asset.isPriced ? 'Pending'.tr(context) : price(asset.metalRate!),
        ),
      if (isAsset && asset.type == AssetType.metals)
        (
          'Valuation method'.tr(context),
          (asset.useTotalValue ? 'Total value' : 'By weight').tr(context),
        ),
      if (isAsset &&
          asset.type == AssetType.metals &&
          asset.customPrice &&
          !asset.useTotalValue)
        ('Price'.tr(context), 'Custom rate'.tr(context)),
      if ((asset?.notes ?? liability?.notes)?.trim().isNotEmpty ?? false)
        ('Notes'.tr(context), (asset?.notes ?? liability!.notes)!.trim()),
    ];

    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final FinanceColors finance = FinanceColors.of(context);
    final Color boxBorder = canvasBoxBorderColor(colors);
    final bool isMarketDerived =
        isAsset &&
        (asset.type.isMarketLinked ||
            (asset.type == AssetType.metals &&
                asset.metal?.ticker != null &&
                !asset.useTotalValue &&
                !asset.customPrice));
    final bool isCalculated = valuation != null && !isSip;
    final String source =
        (isCalculated
                ? 'Calculated from schedule'
                : isSip
                ? 'Market quote + SIP'
                : isMarketDerived
                ? 'Market quote'
                : 'Manual valuation')
            .tr(context);
    // A calculated value is always current, whenever it was last edited.
    final int provenanceTime = isCalculated
        ? 0
        : isMarketDerived
        ? (asset.lastPriceTimestamp ?? 0)
        : (asset?.updatedAt ?? liability!.updatedAt);
    final String sourceLabel = isMarketDerived && !isPriced
        ? '$source · ${'Price pending'.tr(context)}'
        : provenanceTime > 0
        ? '$source · ${relativeTimeSpan(provenanceTime, localizations: AppLocalizations.of(context))}'
        : source;
    final bool showConverted =
        isPriced &&
        !isConversionApproximate &&
        baseCurrency != null &&
        convertedValue != null &&
        currency != baseCurrency;
    final String sharePct =
        (isPriced &&
            !isConversionApproximate &&
            !isSectionTotalApproximate &&
            convertedValue != null &&
            portfolioSectionTotal != null &&
            portfolioSectionTotal! > 0)
        ? oneDecimalPercentageLabel(convertedValue!, portfolioSectionTotal!)
        : '';
    final double shareFraction =
        (sharePct.isNotEmpty && portfolioSectionTotal! > 0)
        ? (convertedValue! / portfolioSectionTotal!).clamp(0.0, 1.0)
        : 0.0;

    // A schedule makes the details longer than a phone, so its primary action
    // stays in reach below them.
    final bool pinPrimary = valuation != null;
    final Widget primaryButton = FilledButton(
      key: primaryKey,
      onPressed: onPrimary,
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      ),
      child: Text(primaryLabel, textAlign: TextAlign.center),
    );
    final Widget content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            if (status != null) ...<Widget>[
              AnimatedCheckBadge(
                color: isAsset ? colors.onPrimaryContainer : finance.negative,
                backgroundColor: isAsset
                    ? colors.primaryContainer
                    : finance.negative.withValues(alpha: 0.14),
                size: 22,
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                status ?? '$kindLabel / $typeLabel'.toUpperCase(),
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.35,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
            IconButton(
              key: closeKey,
              tooltip: 'Close'.tr(context),
              visualDensity: VisualDensity.compact,
              onPressed: canClose ? () => Navigator.of(context).pop() : null,
              icon: const Icon(Icons.close, size: 20),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          name,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontSize: 22,
            fontWeight: FontWeight.w500,
            letterSpacing: -0.6,
            height: 1.25,
            color: colors.onSurface,
          ),
        ),
        if (asset?.customName != null &&
            asset!.customName!.trim().isNotEmpty &&
            asset.customName!.trim() != asset.name) ...<Widget>[
          const SizedBox(height: 2),
          Text(
            asset.name,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 9),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (!isCalculated) ...<Widget>[
                    Icon(
                      isMarketDerived ? Icons.sync : Icons.edit_outlined,
                      size: 13,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: 5),
                  ],
                  Flexible(
                    child: Text(
                      sourceLabel,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          headlineValue,
          key: const ValueKey<String>('holding-glance-headline-value'),
          textAlign: TextAlign.center,
          style: theme.textTheme.displaySmall?.copyWith(
            fontSize: 34,
            fontWeight: FontWeight.w500,
            letterSpacing: -0.8,
            height: 1.3,
            color: isAsset ? colors.primary : finance.negative,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 14),
        if (showConverted || sharePct.isNotEmpty) ...<Widget>[
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (showConverted)
                    _LabeledValue(
                      'Portfolio value ({currency})'
                          .tr(context)
                          .replaceAll('{currency}', baseCurrency!),
                      hideBalances
                          ? CurrencyUtil.maskShort
                          : CurrencyUtil.format(convertedValue!, baseCurrency!),
                      fontSize: 12,
                      weight: FontWeight.w600,
                    ),
                  if (showConverted && sharePct.isNotEmpty)
                    const SizedBox(height: 8),
                  if (sharePct.isNotEmpty) ...<Widget>[
                    _LabeledValue(
                      (isAsset
                              ? 'Share of portfolio assets'
                              : 'Share of portfolio liabilities')
                          .tr(context),
                      sharePct,
                      fontSize: 12,
                      weight: FontWeight.w600,
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      key: const ValueKey<String>(
                        'holding-portfolio-share-bar',
                      ),
                      borderRadius: BorderRadius.circular(999),
                      child: ColoredBox(
                        color: colors.surfaceContainerHigh,
                        child: SizedBox(
                          height: 5,
                          child: TweenAnimationBuilder<double>(
                            tween: Tween<double>(
                              begin: MediaQuery.disableAnimationsOf(context)
                                  ? shareFraction
                                  : 0,
                              end: shareFraction,
                            ),
                            duration: motionDuration(
                              context,
                              const Duration(milliseconds: 340),
                            ),
                            curve: emphasizedDecelerate,
                            builder:
                                (
                                  BuildContext context,
                                  double factor,
                                  Widget? child,
                                ) => FractionallySizedBox(
                                  alignment: AlignmentDirectional.centerStart,
                                  widthFactor: factor.clamp(0.0, 1.0),
                                  child: child,
                                ),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: isAsset
                                    ? finance.positive
                                    : finance.negative,
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (schedule != null && valuation != null) ...<Widget>[
          ScheduleGlanceCard(
            schedule: schedule,
            valuation: valuation,
            currency: currency,
            hideBalances: hideBalances,
            onCorrectUnits: onCorrectUnits,
          ),
          const SizedBox(height: 12),
        ],
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: _PortfolioResolvedRows(
              portfolioId: portfolioId,
              portfolioName: portfolioName,
              rows: detailRows,
            ),
          ),
        ),
        if (notice case final Widget message) ...<Widget>[
          const SizedBox(height: 14),
          message,
        ],
        if (!pinPrimary) ...<Widget>[const SizedBox(height: 22), primaryButton],
        ...actions,
      ],
    );

    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 3, sigmaY: 3),
      child: MotionDialogEntrance(
        child: Dialog(
          backgroundColor: AppStyle.of(context).isEnhanced
              ? Colors.transparent
              : appDialogBackgroundColor(context),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 20,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: boxBorder),
          ),
          child: AppSurface(
            radius: 24,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 375,
                maxHeight: MediaQuery.sizeOf(context).height * 0.85,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Flexible(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        24,
                        12,
                        24,
                        pinPrimary ? 18 : 24,
                      ),
                      child: content,
                    ),
                  ),
                  if (pinPrimary)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(color: colors.outlineVariant),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
                        child: primaryButton,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PortfolioResolvedRows extends StatefulWidget {
  const _PortfolioResolvedRows({
    required this.portfolioId,
    required this.rows,
    this.portfolioName,
  });

  final int portfolioId;
  final String? portfolioName;
  final List<(String, String)> rows;

  @override
  State<_PortfolioResolvedRows> createState() => _PortfolioResolvedRowsState();
}

class _PortfolioResolvedRowsState extends State<_PortfolioResolvedRows> {
  Stream<List<PortfolioEntity>>? _portfolios;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.portfolioName == null) {
      _portfolios ??= AppScope.of(context).portfolioRepository.observeAll();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.portfolioName != null && widget.portfolioName!.isNotEmpty) {
      return _buildList(context, <(String, String)>[
        ('Portfolio'.tr(context), widget.portfolioName!),
        ...widget.rows,
      ]);
    }
    return StreamBuilder<List<PortfolioEntity>>(
      stream: _portfolios,
      builder:
          (
            BuildContext context,
            AsyncSnapshot<List<PortfolioEntity>> snapshot,
          ) {
            final PortfolioEntity? portfolio = snapshot.data
                ?.where((PortfolioEntity item) => item.id == widget.portfolioId)
                .firstOrNull;
            return _buildList(context, <(String, String)>[
              if (portfolio != null) ('Portfolio'.tr(context), portfolio.name),
              ...widget.rows,
            ]);
          },
    );
  }

  Widget _buildList(BuildContext context, List<(String, String)> items) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (int index = 0; index < items.length; index++)
          DecoratedBox(
            decoration: BoxDecoration(
              border: index < items.length - 1
                  ? Border(bottom: BorderSide(color: colors.outlineVariant))
                  : null,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 13),
              child: _LabeledValue(items[index].$1, items[index].$2),
            ),
          ),
      ],
    );
  }
}

/// A label with its value at the far end of the line. The value takes only the
/// width it needs, so a short one leaves room for a long label.
class _LabeledValue extends StatelessWidget {
  const _LabeledValue(
    this.label,
    this.value, {
    this.fontSize = 13,
    this.weight = FontWeight.w500,
  });

  final String label;
  final String value;
  final double fontSize;
  final FontWeight weight;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final TextStyle? style = theme.textTheme.bodySmall?.copyWith(
      fontSize: fontSize,
    );
    return MergeSemantics(
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Text(
                label,
                style: style?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth * 0.68,
              ),
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: style?.copyWith(
                  fontWeight: weight,
                  color: theme.colorScheme.onSurface,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
