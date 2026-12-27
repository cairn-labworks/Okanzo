import 'package:flutter/material.dart';

import '../../domain/model/asset_type.dart';
import '../../domain/model/holding_type.dart';
import '../../domain/model/liability_type.dart';
import '../../domain/model/stock_exchange.dart';
import '../../l10n/app_localizations.dart';
import '../../util/currency_util.dart';
import '../asset/stock_exchange_field.dart';
import '../asset/stock_search_field.dart';
import '../holding/holding_create_screen.dart' show DetectedHoldingKindBanner;
import '../home/home_view_model.dart';
import '../theme/app_material.dart';
import '../theme/theme.dart';
import 'form_components.dart';
import 'guided_tour_overlay.dart' show HomeTourKeys;
import 'holding_editor_chrome.dart';
import 'type_icons.dart';
import 'ui_components.dart';

class HomeTourConfig {
  const HomeTourConfig({
    required this.keys,
    this.previewState,
    this.animatePreviewTotals = false,
    this.showAddHoldingPreview = false,
    this.expandSampleCategory = false,
  });

  final HomeTourKeys keys;
  final HomeState? previewState;
  final bool animatePreviewTotals;
  final bool showAddHoldingPreview;
  final bool expandSampleCategory;
}

class GuidedTourAddHoldingPreview extends StatelessWidget {
  const GuidedTourAddHoldingPreview({this.toggleKey, super.key});

  final Key? toggleKey;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    key: toggleKey,
    onPressed: () {},
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 54),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    icon: const Icon(Icons.add, size: 20),
    label: Text('Add holding'.tr(context)),
  );
}

/// Uses the real editor chrome and fields, without a repository or save action.
class GuidedTourHoldingPreview extends StatefulWidget {
  const GuidedTourHoldingPreview({
    required this.asset,
    required this.currency,
    required this.anchorKey,
    this.tapAnchorKey,
    super.key,
  });

  final bool asset;
  final String currency;
  final Key anchorKey;
  final Key? tapAnchorKey;

  @override
  State<GuidedTourHoldingPreview> createState() =>
      _GuidedTourHoldingPreviewState();
}

class _GuidedTourHoldingPreviewState extends State<GuidedTourHoldingPreview> {
  final TextEditingController _quantity = TextEditingController(text: '12');
  final TextEditingController _amount = TextEditingController(text: '14500');
  final TextEditingController _name = TextEditingController(text: 'Home Loan');
  final TextEditingController _customName = TextEditingController();

  @override
  void dispose() {
    _quantity.dispose();
    _amount.dispose();
    _name.dispose();
    _customName.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool asset = widget.asset;
    final String currency = widget.currency;
    final ThemeData theme = Theme.of(context);
    return AppThemeBackground(
      child: Scaffold(
        key: const ValueKey<String>('guided-tour-holding-preview'),
        appBar: AppBar(
          toolbarHeight: 56,
          leading: IconButton(
            onPressed: () {},
            icon: const Icon(Icons.arrow_back),
          ),
        ),
        bottomNavigationBar: HoldingEditorFooter(
          portfolioId: -1,
          asset: asset,
          amount: asset ? 2700 : 14500,
          currency: currency,
          calculation: asset
              ? '12 × ${CurrencyUtil.format(225, currency)}'
              : null,
          ready: true,
          saving: false,
          onCancel: () {},
          onSave: () {},
        ),
        body: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
          children: <Widget>[
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  'To {portfolio}'
                      .tr(context)
                      .replaceAll('{portfolio}', 'Personal')
                      .toUpperCase(),
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 10,
                    color: theme.colorScheme.onSurfaceVariant,
                    letterSpacing: 1.35,
                  ),
                ),
                const SizedBox(height: 9),
                PageHeading('New entry'.tr(context)),
                const SizedBox(height: 10),
                DetectedHoldingKindBanner(
                  kind: asset ? HoldingKind.asset : HoldingKind.liability,
                ),
                const SizedBox(height: 18),
                if (!asset) ...<Widget>[
                  LabeledTextField(
                    canvas: true,
                    controller: _amount,
                    label: 'Outstanding amount'.tr(context),
                    placeholder: '0.00',
                    prefix: CurrencyUtil.symbol(currency),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    prominent: true,
                    prominentColor: FinanceColors.of(context).negative,
                    supportingText: 'The amount you still owe'.tr(context),
                  ),
                  const SizedBox(height: 12),
                ],
                FormFieldPair(
                  key: widget.anchorKey,
                  first: PickerChip(
                    key: widget.tapAnchorKey,
                    fieldLabel: 'Type'.tr(context),
                    label: asset
                        ? AssetType.stock.displayName.tr(context)
                        : LiabilityType.loan.displayName.tr(context),
                    icon: asset
                        ? assetTypeIcon(AssetType.stock)
                        : liabilityTypeIcon(LiabilityType.loan),
                    supportingText:
                        (asset
                                ? 'e.g. Stock, Cash, Valuables, Real estate'
                                : 'e.g. Loan, Mortgage, Credit card')
                            .tr(context),
                  ),
                  second: CurrencySelector(
                    canvas: true,
                    currency: currency,
                    supportingText: 'e.g. INR, USD, EUR, GBP'.tr(context),
                    compact: true,
                    onTap: () {},
                  ),
                ),
                if (asset) ...<Widget>[
                  const SizedBox(height: 18),
                  StockExchangeField(
                    selected: StockExchange.us,
                    preferredExchanges: const <StockExchange>[StockExchange.us],
                    onSelected: (_) {},
                    onSavePreferences: (_) async {},
                    canvas: true,
                    compact: true,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Company or Ticker'.tr(context),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 7),
                  MarketHoldingPicker(
                    symbol: 'AAPL',
                    name: 'Apple Inc.',
                    currency: currency,
                  ),
                  const SizedBox(height: 7),
                  Text(
                    'e.g. {ticker}, AIR.PA, or RELIANCE.BO'
                        .tr(context)
                        .replaceAll('{ticker}', 'AAPL'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 11.5,
                      height: 1.4,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 14),
                  LabeledTextField(
                    canvas: true,
                    controller: _quantity,
                    label: 'Quantity'.tr(context),
                    placeholder: 'e.g. {symbol}'
                        .tr(context)
                        .replaceAll('{symbol}', '10'),
                    supportingText: 'Shares held (e.g. 10)'.tr(context),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: () {},
                      style: TextButton.styleFrom(padding: EdgeInsets.zero),
                      icon: const Icon(Icons.refresh, size: 16),
                      label: Text('Fetch latest price'.tr(context)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OptionalCustomNameField(
                    controller: _customName,
                    label: 'Custom name (optional)'.tr(context),
                    placeholder: 'Apple Inc.',
                    onChanged: (_) {},
                  ),
                  const SizedBox(height: 56),
                ] else ...<Widget>[
                  const SizedBox(height: 14),
                  LabeledTextField(
                    canvas: true,
                    controller: _name,
                    label: 'Name'.tr(context),
                    placeholder: LiabilityType.loan.nameExample.tr(context),
                    maxLength: 60,
                  ),
                  const SizedBox(height: 24),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
