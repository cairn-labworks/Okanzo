import 'package:flutter/material.dart';

import '../../data/local/entity/portfolio_entity.dart';
import '../../di/app_container.dart';
import '../../domain/model/net_worth_trend.dart';
import '../../l10n/app_localizations.dart';
import '../../util/currency_util.dart';
import '../components/donut_chart.dart';
import '../components/net_worth_trend_card.dart';
import '../components/ui_components.dart';
import '../theme/colors.dart';
import '../theme/motion.dart';
import '../theme/theme.dart';
import '../theme/app_material.dart';
import 'chart_format.dart';
import 'statistics_view_model.dart';

/// Donut-chart breakdown of the active portfolio.
class StatisticsScreen extends StatefulWidget {
  const StatisticsScreen({
    this.onOpenSettings,
    this.showcaseTourKey,
    this.plotTourKey,
    this.previewState,
    this.previewSelectedIndex,
    super.key,
  });

  final VoidCallback? onOpenSettings;
  final Key? showcaseTourKey;
  final Key? plotTourKey;
  final StatisticsState? previewState;
  final int? previewSelectedIndex;

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen> {
  StatisticsViewModel? _viewModel;
  late final AppLifecycleListener _lifecycleListener;
  final ValueNotifier<int?> _trendSelection = ValueNotifier<int?>(null);
  final ValueNotifier<int?> _overviewSelection = ValueNotifier<int?>(null);
  final ValueNotifier<int?> _assetsSelection = ValueNotifier<int?>(null);
  final ValueNotifier<int?> _liabilitiesSelection = ValueNotifier<int?>(null);

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onResume: () => _viewModel?.onAppResumed(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_viewModel != null) return;
    final AppContainer container = AppScope.of(context);
    _viewModel = StatisticsViewModel(
      settingsRepository: container.settingsRepository,
      portfolioRepository: container.portfolioRepository,
      assetRepository: container.assetRepository,
      liabilityRepository: container.liabilityRepository,
      fxRepository: container.fxRepository,
      snapshotRepository: container.snapshotRepository,
      clock: container.clock,
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    _trendSelection.dispose();
    _overviewSelection.dispose();
    _assetsSelection.dispose();
    _liabilitiesSelection.dispose();
    _viewModel?.dispose();
    super.dispose();
  }

  void _clearAllSelections() {
    _trendSelection.value = null;
    _overviewSelection.value = null;
    _assetsSelection.value = null;
    _liabilitiesSelection.value = null;
  }

  @override
  Widget build(BuildContext context) {
    final StatisticsViewModel viewModel = _viewModel!;
    final FinanceColors finance = FinanceColors.of(context);
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    return ListenableBuilder(
      listenable: viewModel,
      builder: (BuildContext context, _) {
        final StatisticsState state = widget.previewState ?? viewModel.state;
        final double usableHeight =
            MediaQuery.sizeOf(context).height -
            MediaQuery.viewPaddingOf(context).vertical;
        final bool compactTrendSpotlight =
            widget.showcaseTourKey != null &&
            (usableHeight < 780 ||
                MediaQuery.textScalerOf(context).scale(1) > 1.3);
        return Scaffold(
          appBar: AppBar(
            toolbarHeight: 56,
            titleSpacing: 24,
            title: _PortfolioMenuTitle(
              portfolios: state.portfolios,
              activeName:
                  state.activePortfolio?.name ?? 'Statistics'.tr(context),
              onSelect: (int id) {
                _clearAllSelections();
                viewModel.selectPortfolio(id);
              },
            ),
            actions: <Widget>[
              HideBalancesButton(
                hideBalances: state.hideBalances,
                onPressed: viewModel.toggleHideBalances,
              ),
              if (widget.onOpenSettings != null)
                IconButton(
                  onPressed: widget.onOpenSettings,
                  tooltip: 'Settings'.tr(context),
                  icon: const Icon(Icons.settings_outlined),
                ),
            ],
          ),
          body: !state.hasAnything
              ? Center(
                  child: SingleChildScrollView(
                    child: EmptyState(
                      key: widget.showcaseTourKey,
                      icon: Icons.pie_chart,
                      title: 'Nothing to chart yet'.tr(context),
                      subtitle:
                          'Add assets or liabilities to this portfolio to '
                                  'see its breakdown.'
                              .tr(context),
                    ),
                  ),
                )
              : GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _clearAllSelections,
                  child: ListView(
                    padding: const EdgeInsets.only(
                      top: 16,
                      bottom: 24,
                      left: 24,
                      right: 24,
                    ),
                    children: <Widget>[
                      if (state.netWorthHistoryEnabled)
                        ValueListenableBuilder<int?>(
                          valueListenable: _trendSelection,
                          builder:
                              (BuildContext context, int? trendSelection, _) =>
                                  NetWorthTrendCard(
                                    series: state.trendSeries,
                                    portfolioId: state.activePortfolio?.id,
                                    hideBalances: state.hideBalances,
                                    simpleNetWorth: state.simpleNetWorth,
                                    showBreakdownSeries:
                                        state.showTrendBreakdown,
                                    snapshotCadence: state.snapshotCadence,
                                    hasHoldings: state.hasHoldings,
                                    tourKey: widget.showcaseTourKey,
                                    plotTourKey: widget.plotTourKey,
                                    compactTourSpotlight: compactTrendSpotlight,
                                    pinnedIndex: widget.previewState != null
                                        ? widget.previewSelectedIndex
                                        : trendSelection,
                                    onPinnedIndexChanged:
                                        widget.previewState != null
                                        ? (_) {}
                                        : (int? index) =>
                                              _trendSelection.value = index,
                                    onRangeChanged: widget.previewState != null
                                        ? (_) {}
                                        : (TrendRange range) {
                                            _trendSelection.value = null;
                                            viewModel.setTrendRange(range);
                                          },
                                    onToggleBreakdownSeries:
                                        widget.previewState != null
                                        ? () {}
                                        : viewModel.toggleTrendBreakdown,
                                  ),
                        ),
                      if (state.hasHoldings) ...<Widget>[
                        if (state.netWorthHistoryEnabled)
                          const SizedBox(height: 16),
                        ValueListenableBuilder<int?>(
                          valueListenable: _overviewSelection,
                          builder:
                              (
                                BuildContext context,
                                int? overviewSelection,
                                _,
                              ) => _ChartCard(
                                title: 'Overview'.tr(context),
                                subtitle: 'Assets vs. liabilities'.tr(context),
                                slices: <PieSlice>[
                                  if (state.totalAssets > 0)
                                    PieSlice(
                                      'Assets'.tr(context),
                                      state.totalAssets,
                                      finance.positive,
                                    ),
                                  if (state.totalLiabilities > 0)
                                    PieSlice(
                                      'Liabilities'.tr(context),
                                      state.totalLiabilities,
                                      finance.negative,
                                    ),
                                ],
                                defaultCenterLabel: 'Net worth'.tr(context),
                                defaultCenterValue: state.netWorth,
                                baseCurrency: state.baseCurrency,
                                hideBalances: state.hideBalances,
                                selectedIndex: overviewSelection,
                                onSelectedChange: (int? index) =>
                                    _overviewSelection.value = index,
                              ),
                        ),
                      ],
                      if (state.hasAssets) ...<Widget>[
                        const SizedBox(height: 16),
                        ValueListenableBuilder<int?>(
                          valueListenable: _assetsSelection,
                          builder:
                              (BuildContext context, int? assetsSelection, _) =>
                                  _ChartCard(
                                    title: 'Assets'.tr(context),
                                    subtitle: 'By type'.tr(context),
                                    slices: <PieSlice>[
                                      for (
                                        int i = 0;
                                        i < state.assetsByType.length;
                                        i++
                                      )
                                        PieSlice(
                                          state.assetsByType[i].label.tr(
                                            context,
                                          ),
                                          state.assetsByType[i].amount,
                                          assetChartColorAt(i, dark: dark),
                                        ),
                                    ],
                                    defaultCenterLabel: 'Assets'.tr(context),
                                    defaultCenterValue: state.totalAssets,
                                    baseCurrency: state.baseCurrency,
                                    hideBalances: state.hideBalances,
                                    selectedIndex: assetsSelection,
                                    onSelectedChange: (int? index) =>
                                        _assetsSelection.value = index,
                                  ),
                        ),
                      ],
                      if (state.hasLiabilities) ...<Widget>[
                        const SizedBox(height: 16),
                        ValueListenableBuilder<int?>(
                          valueListenable: _liabilitiesSelection,
                          builder:
                              (
                                BuildContext context,
                                int? liabilitiesSelection,
                                _,
                              ) => _ChartCard(
                                title: 'Liabilities'.tr(context),
                                subtitle: 'By type'.tr(context),
                                isLiabilityCard: true,
                                slices: <PieSlice>[
                                  for (
                                    int i = 0;
                                    i < state.liabilitiesByType.length;
                                    i++
                                  )
                                    PieSlice(
                                      state.liabilitiesByType[i].label.tr(
                                        context,
                                      ),
                                      state.liabilitiesByType[i].amount,
                                      liabilityChartColorAt(i, dark: dark),
                                    ),
                                ],
                                defaultCenterLabel: 'Liabilities'.tr(context),
                                defaultCenterValue: state.totalLiabilities,
                                baseCurrency: state.baseCurrency,
                                hideBalances: state.hideBalances,
                                selectedIndex: liabilitiesSelection,
                                onSelectedChange: (int? index) =>
                                    _liabilitiesSelection.value = index,
                              ),
                        ),
                      ],
                    ],
                  ),
                ),
        );
      },
    );
  }
}

class _PortfolioMenuTitle extends StatelessWidget {
  const _PortfolioMenuTitle({
    required this.portfolios,
    required this.activeName,
    required this.onSelect,
  });

  final List<PortfolioEntity> portfolios;
  final String activeName;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final Widget label = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 8, 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.folder_outlined,
              size: 16,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                activeName,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.keyboard_arrow_down,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
    if (portfolios.isEmpty) return label;
    return PopupMenuButton<int>(
      tooltip: 'Switch portfolio'.tr(context),
      position: PopupMenuPosition.under,
      borderRadius: BorderRadius.circular(999),
      onSelected: onSelect,
      itemBuilder: (BuildContext context) => <PopupMenuEntry<int>>[
        for (final PortfolioEntity portfolio in portfolios)
          PopupMenuItem<int>(
            value: portfolio.id,
            child: Text(
              portfolio.name +
                  (portfolio.isDefault ? '  •  ${'Default'.tr(context)}' : ''),
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: label,
      ),
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({
    required this.title,
    required this.subtitle,
    required this.slices,
    required this.defaultCenterLabel,
    required this.defaultCenterValue,
    required this.baseCurrency,
    required this.hideBalances,
    required this.selectedIndex,
    required this.onSelectedChange,
    this.isLiabilityCard = false,
  });

  final String title;
  final String subtitle;
  final List<PieSlice> slices;
  final String defaultCenterLabel;
  final double defaultCenterValue;
  final String baseCurrency;
  final bool hideBalances;
  final int? selectedIndex;
  final ValueChanged<int?> onSelectedChange;
  final bool isLiabilityCard;

  String _money(double amount) => hideBalances
      ? CurrencyUtil.masked(baseCurrency)
      : CurrencyUtil.format(amount, baseCurrency);

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    // Guard against a stale index if the underlying data shrinks.
    final int? selected =
        (selectedIndex != null &&
            selectedIndex! >= 0 &&
            selectedIndex! < slices.length)
        ? selectedIndex
        : null;
    final PieSlice? selectedSlice = selected == null ? null : slices[selected];
    final double total = slices.fold<double>(
      0,
      (double sum, PieSlice slice) => sum + slice.value,
    );

    final Color borderColor = isLiabilityCard
        ? Color.lerp(
            theme.colorScheme.outlineVariant,
            FinanceColors.of(context).negative,
            0.30,
          )!
        : theme.colorScheme.outlineVariant;

    return AppCard(
      color: theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(shapeLarge),
        side: BorderSide(color: borderColor),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Center(
              child: DonutChart(
                slices: slices,
                selectedIndex: selected,
                onSelect: onSelectedChange,
                child: _DonutCenterReadout(
                  label: selectedSlice?.label ?? defaultCenterLabel,
                  amount: selectedSlice?.value ?? defaultCenterValue,
                  baseCurrency: baseCurrency,
                  hideBalances: hideBalances,
                  percentageText: selectedSlice == null
                      ? null
                      : percentageLabel(selectedSlice.value, total),
                ),
              ),
            ),
            const SizedBox(height: 16),
            for (int index = 0; index < slices.length; index++)
              _LegendRow(
                color: slices[index].color,
                label: slices[index].label,
                percentageText: oneDecimalPercentageLabel(
                  slices[index].value,
                  total,
                ),
                valueText: _money(slices[index].value),
                highlighted: selected == index,
                onTap: () => onSelectedChange(selected == index ? null : index),
              ),
          ],
        ),
      ),
    );
  }
}

class _DonutCenterReadout extends StatelessWidget {
  const _DonutCenterReadout({
    required this.label,
    required this.amount,
    required this.baseCurrency,
    required this.hideBalances,
    this.percentageText,
  });

  final String label;
  final double amount;
  final String baseCurrency;
  final bool hideBalances;
  final String? percentageText;

  static const List<FontFeature> _tabular = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final TextStyle? valueStyle = theme.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w600,
      fontFeatures: _tabular,
    );
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final String fullValue = hideBalances
            ? CurrencyUtil.masked(baseCurrency)
            : CurrencyUtil.format(amount, baseCurrency);
        String displayValue = fullValue;
        if (!hideBalances && constraints.maxWidth.isFinite) {
          final String compactValue = CurrencyUtil.formatCompact(
            amount,
            baseCurrency,
          );
          if (compactValue != fullValue &&
              compactValue.length < fullValue.length) {
            final TextPainter painter = TextPainter(
              text: TextSpan(text: fullValue, style: valueStyle),
              textDirection: TextDirection.ltr,
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: 1,
            )..layout();
            final double fullWidth = painter.width;
            painter.dispose();
            displayValue = selectDonutCenterAmount(
              fullText: fullValue,
              compactText: compactValue,
              fullTextWidth: fullWidth,
              maxWidth: constraints.maxWidth,
            );
          }
        }
        final bool isCompacted = displayValue != fullValue;
        Widget valueWidget = FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            displayValue,
            semanticsLabel: isCompacted ? fullValue : null,
            textDirection: TextDirection.ltr,
            maxLines: 1,
            softWrap: false,
            textAlign: TextAlign.center,
            style: valueStyle,
          ),
        );
        if (isCompacted) {
          valueWidget = Tooltip(
            message: fullValue,
            triggerMode: TooltipTriggerMode.longPress,
            child: valueWidget,
          );
        }
        return BalanceVeilSwitch(
          valueKey: '$label:$displayValue:${percentageText ?? ''}',
          masked: hideBalances,
          alignment: Alignment.center,
          travel: 4,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              valueWidget,
              if (percentageText != null && percentageText!.isNotEmpty)
                Text(
                  percentageText!,
                  textDirection: TextDirection.ltr,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontFeatures: _tabular,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _LegendRow extends StatelessWidget {
  const _LegendRow({
    required this.color,
    required this.label,
    required this.percentageText,
    required this.valueText,
    required this.highlighted,
    required this.onTap,
  });

  final Color color;
  final String label;
  final String percentageText;
  final String valueText;
  final bool highlighted;
  final VoidCallback onTap;

  static const List<FontFeature> _tabular = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FontWeight weight = highlighted ? FontWeight.w600 : FontWeight.normal;
    final Color highlight = theme.colorScheme.onSurface;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(shapeSmall),
      child: AnimatedContainer(
        duration: interactionDuration(context),
        curve: interactionCurve,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(shapeSmall),
          color: highlight.withValues(alpha: highlighted ? 0.10 : 0),
        ),
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final double maxValueWidth = constraints.maxWidth.isFinite
                ? constraints.maxWidth * 0.58
                : double.infinity;
            return Row(
              children: <Widget>[
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: weight,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxValueWidth),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerEnd,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (percentageText.isNotEmpty) ...<Widget>[
                          Text(
                            percentageText,
                            textDirection: TextDirection.ltr,
                            maxLines: 1,
                            softWrap: false,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: weight,
                              color: theme.colorScheme.onSurfaceVariant,
                              fontFeatures: _tabular,
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Text(
                          valueText,
                          textDirection: TextDirection.ltr,
                          maxLines: 1,
                          softWrap: false,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: weight,
                            color: theme.colorScheme.onSurface,
                            fontFeatures: _tabular,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
