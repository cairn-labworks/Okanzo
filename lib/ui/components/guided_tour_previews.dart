import 'package:flutter/material.dart';

import '../../domain/model/asset_type.dart';
import '../../domain/model/liability_type.dart';
import '../../l10n/app_localizations.dart';
import '../../util/currency_util.dart';
import '../home/home_view_model.dart';
import 'guided_tour_overlay.dart' show HomeTourKeys;
import 'type_icons.dart';
import 'ui_components.dart';

/// Bundles all Home-surface Guided Tour anchors and optional sample-preview
/// flags into a single parameter on `HomeScreen`.
class HomeTourConfig {
  const HomeTourConfig({
    required this.keys,
    this.previewState,
    this.animatePreviewTotals = false,
    this.expandAddHoldingPreview = false,
    this.expandSampleCategory = false,
  });

  final HomeTourKeys keys;
  final HomeState? previewState;
  final bool animatePreviewTotals;
  final bool expandAddHoldingPreview;
  final bool expandSampleCategory;
}

/// Animated expanded morph preview of `AddHoldingButton` displayed on Step 2.
/// Places [key] on the stationary outer [SizedBox] while scaling the visual
/// surface inside it, so spotlight cutout measurement hits settled bounds
/// immediately on the first frame.
class GuidedTourAddHoldingPreview extends StatelessWidget {
  const GuidedTourAddHoldingPreview({super.key});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool reducedMotion = MediaQuery.disableAnimationsOf(context);
    final double width = (MediaQuery.sizeOf(context).width - 32).clamp(
      180.0,
      272.0,
    );

    return SizedBox(
      width: width,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: reducedMotion ? 1 : 0.88, end: 1),
        duration: reducedMotion
            ? Duration.zero
            : const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        builder: (BuildContext context, double scale, Widget? child) =>
            Transform.scale(
              scale: scale,
              alignment: AlignmentDirectional.bottomEnd,
              child: child,
            ),
        child: Material(
          color: colors.primary,
          elevation: 8,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    _ExpandedChoiceTile(
                      icon: Icons.trending_up,
                      label: 'An asset'.tr(context),
                      subtitle: 'Something you own'.tr(context),
                      iconColor: const Color(0xFF27583B),
                      iconBackground: const Color(0xFFB8D7B1),
                    ),
                    const SizedBox(height: 8),
                    _ExpandedChoiceTile(
                      icon: Icons.trending_down,
                      label: 'A liability'.tr(context),
                      subtitle: 'Something you owe'.tr(context),
                      iconColor: const Color(0xFF754424),
                      iconBackground: const Color(0xFFF0D7B9),
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                color: colors.onPrimary.withValues(alpha: 0.14),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                child: Row(
                  children: <Widget>[
                    Transform.rotate(
                      angle: 0.785398,
                      child: Icon(
                        Icons.add,
                        size: 20,
                        color: Color.lerp(
                          colors.onPrimary,
                          colors.primary,
                          0.2,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Close'.tr(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: Color.lerp(
                            colors.onPrimary,
                            colors.primary,
                            0.2,
                          ),
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExpandedChoiceTile extends StatelessWidget {
  const _ExpandedChoiceTile({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.iconColor,
    required this.iconBackground,
  });

  final IconData icon;
  final String label;
  final String subtitle;
  final Color iconColor;
  final Color iconBackground;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color foreground = theme.colorScheme.onPrimary;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: foreground.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Row(
          children: <Widget>[
            DecoratedBox(
              decoration: BoxDecoration(
                color: iconBackground,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(icon, size: 20, color: iconColor),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: foreground,
                      fontSize: 10.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Read-only, keyboard-free preview of Okanzo's Add Asset / Add Liability
/// editor chrome displayed during Guided Tour Steps 3 and 4, keeping the
/// spotlight [anchorKey] on stationary outer bounds while animating content
/// and live valuations inside.
class GuidedTourHoldingPreview extends StatelessWidget {
  const GuidedTourHoldingPreview({
    required this.asset,
    required this.currency,
    required this.anchorKey,
    super.key,
  });

  final bool asset;
  final String currency;
  final Key anchorKey;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool reducedMotion = MediaQuery.disableAnimationsOf(context);
    const int shareQuantity = 12;
    const double sharePrice = 225;
    final double targetAmount = asset ? shareQuantity * sharePrice : 14500;
    final String unitPrice = CurrencyUtil.format(sharePrice, currency);

    return Scaffold(
      key: const ValueKey<String>('guided-tour-holding-preview'),
      appBar: AppBar(
        toolbarHeight: 44,
        centerTitle: true,
        leading: IconButton(
          onPressed: null,
          icon: Icon(Icons.arrow_back, color: colors.onSurface),
        ),
        title: Text(
          'OKANZO',
          style: theme.textTheme.labelSmall?.copyWith(
            letterSpacing: 2,
            color: colors.onSurfaceVariant,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
        children: <Widget>[
          Column(
            key: anchorKey,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AnimatedSwitcher(
                duration: reducedMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder: (
                  Widget? currentChild,
                  List<Widget> previousChildren,
                ) => currentChild ?? const SizedBox.shrink(),
                child: TweenAnimationBuilder<double>(
                  key: ValueKey<bool>(asset),
                  tween: Tween<double>(begin: reducedMotion ? 1 : 0, end: 1),
                  duration: reducedMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 440),
                  curve: Curves.easeOutCubic,
                  builder: (BuildContext context, double progress, _) {
                    final double animatedAmount = targetAmount * progress;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            for (final bool kind in <bool>[true, false])
                              Flexible(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    border: Border(
                                      bottom: BorderSide(
                                        width: 2,
                                        color: kind == asset
                                            ? colors.primary
                                            : Colors.transparent,
                                      ),
                                    ),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    child: Text(
                                      (kind
                                              ? 'Asset / I own'
                                              : 'Liability / I owe')
                                          .tr(context),
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: kind == asset
                                                ? colors.primary
                                                : colors.onSurfaceVariant,
                                            fontWeight: kind == asset
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        PageHeading(
                          (asset ? 'Add asset' : 'Add liability').tr(context),
                        ),
                        const SizedBox(height: 10),
                        if (asset) ...<Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: _PreviewFieldBox(
                                  label: 'Type'.tr(context),
                                  value: AssetType.stock.displayName.tr(
                                    context,
                                  ),
                                  icon: assetTypeIcon(AssetType.stock),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _PreviewFieldBox(
                                  label: 'Currency'.tr(context),
                                  value: currency,
                                  icon: currencyIcon(currency),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: colors.outlineVariant),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              child: Row(
                                children: <Widget>[
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colors.primaryContainer,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      'AAPL',
                                      maxLines: 1,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: colors.onPrimaryContainer,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          'Apple Inc.',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                        Text(
                                          'AAPL · $unitPrice',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: colors.onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  _PreviewQuantityChip(
                                    value: '× $shareQuantity',
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ] else ...<Widget>[
                          Container(
                            padding: const EdgeInsets.only(bottom: 8),
                            decoration: BoxDecoration(
                              border: Border(
                                bottom: BorderSide(
                                  color: colors.primary,
                                  width: 1.5,
                                ),
                              ),
                            ),
                            child: Text(
                              CurrencyUtil.format(animatedAmount, currency),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.headlineSmall?.copyWith(
                                color: colors.primary,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: _PreviewFieldBox(
                                  label: 'Type'.tr(context),
                                  value: LiabilityType.loan.displayName.tr(
                                    context,
                                  ),
                                  icon: liabilityTypeIcon(LiabilityType.loan),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _PreviewFieldBox(
                                  label: 'Currency'.tr(context),
                                  value: currency,
                                  icon: currencyIcon(currency),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          _PreviewFieldBox(
                            label: 'Name'.tr(context),
                            value: 'Home Loan',
                            icon: Icons.edit_outlined,
                          ),
                        ],
                        const SizedBox(height: 10),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: colors.outlineVariant),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                          Text(
                                            (asset
                                                    ? 'Estimated value'
                                                    : 'Outstanding amount')
                                                .tr(context),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.labelMedium
                                                ?.copyWith(
                                                  color:
                                                      colors.onSurfaceVariant,
                                                ),
                                          ),
                                          if (asset)
                                            Text(
                                              '$shareQuantity × $unitPrice',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(
                                                    color:
                                                        colors.onSurfaceVariant,
                                                  ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        CurrencyUtil.format(
                                          animatedAmount,
                                          currency,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.end,
                                        style: theme.textTheme.titleLarge
                                            ?.copyWith(
                                              color: colors.primary,
                                              fontWeight: FontWeight.w600,
                                              fontFeatures: const <FontFeature>[
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: colors.primary,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    child: Center(
                                      child: Text(
                                        (asset
                                                ? 'Save asset'
                                                : 'Save liability')
                                            .tr(context),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelLarge
                                            ?.copyWith(
                                              color: colors.onPrimary,
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                    ),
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
            ],
          ),
        ],
      ),
    );
  }
}

class _PreviewQuantityChip extends StatelessWidget {
  const _PreviewQuantityChip({required this.value});

  final String value;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        value,
        style: theme.textTheme.labelSmall?.copyWith(
          color: colors.onSecondaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _PreviewFieldBox extends StatelessWidget {
  const _PreviewFieldBox({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: <Widget>[
                Icon(icon, size: 15, color: colors.primary),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: colors.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
