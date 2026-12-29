import 'package:flutter/material.dart';

import '../../data/local/entity/portfolio_entity.dart';
import '../../di/app_container.dart';
import '../../l10n/app_localizations.dart';
import '../../util/currency_util.dart';
import '../theme/theme.dart';
import '../theme/app_material.dart';
import '../theme/app_style.dart';
import '../theme/motion.dart';
import 'ui_components.dart';

class HoldingEditorHeading extends StatelessWidget {
  const HoldingEditorHeading({
    required this.portfolioId,
    required this.title,
    required this.asset,
    this.onKindSelected,
    this.enabled = true,
    this.portfolioName,
    super.key,
  });

  final int portfolioId;
  final String title;
  final bool asset;
  final bool enabled;
  final ValueChanged<bool>? onKindSelected;
  final String? portfolioName;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FinanceColors finance = FinanceColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (onKindSelected != null) ...<Widget>[
          Row(
            children: <Widget>[
              for (final bool kind in <bool>[true, false])
                Flexible(
                  child: Semantics(
                    selected: kind == asset,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            width: 2,
                            color: kind == asset
                                ? (kind
                                      ? theme.colorScheme.primary
                                      : finance.negative)
                                : Colors.transparent,
                          ),
                        ),
                      ),
                      child: TextButton(
                        onPressed: enabled ? () => onKindSelected!(kind) : null,
                        style: TextButton.styleFrom(
                          foregroundColor: kind == asset
                              ? (kind
                                    ? theme.colorScheme.primary
                                    : finance.negative)
                              : theme.colorScheme.onSurfaceVariant,
                          textStyle: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: kind == asset
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                          minimumSize: const Size(48, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 13),
                        ),
                        child: Text(
                          (kind ? 'Asset / I own' : 'Liability / I owe').tr(
                            context,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 23),
        ],
        if (portfolioName case final String name)
          Text(
            'To {portfolio}'
                .tr(context)
                .replaceAll('{portfolio}', name)
                .toUpperCase(),
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10,
              color: theme.colorScheme.onSurfaceVariant,
              letterSpacing: 1.35,
            ),
          )
        else
          HoldingPortfolioLabel(
            portfolioId: portfolioId,
            template: 'To {portfolio}'.tr(context),
            uppercase: true,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10,
              color: theme.colorScheme.onSurfaceVariant,
              letterSpacing: 1.35,
            ),
          ),
        const SizedBox(height: 9),
        PageHeading(title),
        const SizedBox(height: 10),
        Text(
          (asset
                  ? 'A little more of your picture, in one place.'
                  : 'Keep what you owe in perspective.')
              .tr(context),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.65,
          ),
        ),
        const SizedBox(height: 18),
      ],
    );
  }
}

class HoldingPortfolioLabel extends StatefulWidget {
  const HoldingPortfolioLabel({
    required this.portfolioId,
    this.template = '{portfolio}',
    this.uppercase = false,
    this.alignmentEnd = false,
    this.style,
    super.key,
  });

  final int portfolioId;
  final String template;
  final bool uppercase;
  final bool alignmentEnd;
  final TextStyle? style;

  @override
  State<HoldingPortfolioLabel> createState() => _HoldingPortfolioLabelState();
}

class _HoldingPortfolioLabelState extends State<HoldingPortfolioLabel> {
  Stream<List<PortfolioEntity>>? _portfolios;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _portfolios ??= AppScope.of(context).portfolioRepository.observeAll();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<PortfolioEntity>>(
    stream: _portfolios,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Text('Could not load portfolio.'.tr(context));
      }
      final PortfolioEntity? portfolio = snapshot.data
          ?.where((portfolio) => portfolio.id == widget.portfolioId)
          .firstOrNull;
      return portfolio == null
          ? const SizedBox.shrink()
          : Text(
              widget.uppercase
                  ? widget.template
                        .replaceAll('{portfolio}', portfolio.name)
                        .toUpperCase()
                  : widget.template.replaceAll('{portfolio}', portfolio.name),
              style: widget.style,
              textAlign: widget.alignmentEnd ? TextAlign.end : null,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            );
    },
  );
}

/// What a navigation bar or cutout takes from the sides of a phone held
/// sideways.
EdgeInsets sideInsetsOf(BuildContext context) =>
    MediaQuery.paddingOf(context).copyWith(top: 0, bottom: 0);

/// The live value of a holding and the action that keeps it. The editors and
/// the schedule sheet share it, so that the value never moves between them.
class HoldingEditorFooter extends StatelessWidget {
  const HoldingEditorFooter({
    required this.asset,
    required this.amount,
    required this.currency,
    required this.ready,
    required this.saving,
    required this.onSave,
    this.priced = true,
    this.calculation,
    this.amountError,
    this.actionLabel,
    this.actionKey,
    this.compact = false,
    super.key,
  });

  final bool asset;

  /// Null while there is nothing to calculate yet, which shows as a dash.
  final double? amount;
  final String currency;
  final bool ready;
  final bool saving;
  final bool priced;
  final String? calculation;
  final String? amountError;

  /// Replaces "Save asset" or "Save liability".
  final String? actionLabel;
  final Key? actionKey;

  /// On a screen too short for the keyboard, this footer and a field together,
  /// leaves out the hint, and with large text also the calculation.
  final bool compact;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final double keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final double screenHeight = MediaQuery.sizeOf(context).height;
    // On a phone held sideways, this would cover the field being typed in.
    if (keyboard > 0 && screenHeight - keyboard < 260) {
      return SizedBox(height: keyboard);
    }
    final double navigationBar = MediaQuery.paddingOf(context).bottom;
    final double? knownAmount = amountError == null ? amount : null;
    final double textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final bool tight =
        compact && keyboard > 0 && screenHeight < 720 * textScale;
    final Widget value = Text(
      knownAmount == null ? '—' : CurrencyUtil.format(knownAmount, currency),
      key: ValueKey<String>(
        asset ? 'asset-estimated-value' : 'liability-outstanding-amount',
      ),
      textAlign: TextAlign.end,
      style: theme.textTheme.headlineSmall?.copyWith(
        fontSize: 26,
        height: 1.1,
        letterSpacing: -0.65,
        fontWeight: FontWeight.w600,
        color: asset ? colors.primary : FinanceColors.of(context).negative,
        fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
      ),
    );
    final String? effectiveCalculation =
        knownAmount != null && !(tight && textScale > 1.3)
        ? (calculation ??
              (asset
                  ? (priced
                        ? 'Current value in {currency}'
                              .tr(context)
                              .replaceAll('{currency}', currency)
                        : '0 × ${CurrencyUtil.format(0, currency)} · ${'price not fetched yet'.tr(context)}')
                  : null))
        : null;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: AppSurface(
        radius: 0,
        control: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: AppStyle.of(context).isEnhanced
                ? Colors.transparent
                : theme.scaffoldBackgroundColor,
            border: Border(top: BorderSide(color: colors.outlineVariant)),
          ),
          child: Padding(
            padding:
                EdgeInsets.fromLTRB(
                  24,
                  tight ? 8 : 14,
                  24,
                  navigationBar > 0
                      ? navigationBar + 8
                      : tight
                      ? 10
                      : 14,
                ) +
                sideInsetsOf(context),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Container(
                  padding: tight
                      ? EdgeInsets.zero
                      : const EdgeInsets.only(top: 2, bottom: 13),
                  decoration: tight
                      ? null
                      : BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: colors.outlineVariant),
                          ),
                        ),
                  child: LayoutBuilder(
                    builder:
                        (
                          BuildContext context,
                          BoxConstraints constraints,
                        ) => Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Text(
                                    (asset
                                            ? 'Estimated value'
                                            : 'Outstanding amount')
                                        .tr(context),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                      fontWeight: FontWeight.w500,
                                      height: 1.25,
                                    ),
                                  ),
                                  if (effectiveCalculation != null &&
                                      effectiveCalculation
                                          .isNotEmpty) ...<Widget>[
                                    const SizedBox(height: 4),
                                    Text(
                                      effectiveCalculation,
                                      key: ValueKey<String>(
                                        priced
                                            ? 'asset-valuation-caption'
                                            : 'asset-valuation-pending-caption',
                                      ),
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            fontSize: 11.5,
                                            height: 1.35,
                                            color: colors.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 14),
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: constraints.maxWidth * 0.52,
                              ),
                              child: BalanceVeilSwitch(
                                valueKey:
                                    '$asset|$currency|${knownAmount == null}',
                                masked: false,
                                alignment: AlignmentDirectional.centerEnd,
                                travel: 0,
                                // A number broken over two lines misleads.
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: value,
                                ),
                              ),
                            ),
                          ],
                        ),
                  ),
                ),
                SizedBox(height: tight ? 8 : 12),
                FilledButton(
                  key: actionKey,
                  onPressed: !ready || saving ? null : onSave,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(13),
                    ),
                  ),
                  child: saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          actionLabel ??
                              (asset ? 'Save asset' : 'Save liability').tr(
                                context,
                              ),
                        ),
                ),
                if (!tight) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(
                    (amountError ??
                            (!ready
                                ? 'Complete the required fields with valid values.'
                                : !priced
                                ? 'Ready to save without a price; refresh when available.'
                                : 'All required details are ready.'))
                        .tr(context),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10,
                      height: 1.5,
                      color: amountError == null
                          ? colors.onSurfaceVariant
                          : colors.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
