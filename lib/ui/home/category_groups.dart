import '../../data/local/entity/asset_entity.dart';
import '../../data/local/entity/liability_entity.dart';
import '../../data/repository/currency_converter.dart';
import '../../domain/model/asset_type.dart';
import '../../domain/model/holding_schedule.dart';
import '../../domain/model/liability_type.dart';
import '../../util/currency_util.dart';
import '../asset/asset_form_state.dart' show formatInput;

/// A single asset within a category, paired with its value already converted to
/// the portfolio's base currency so the expanded row can show the same currency
/// as the group total.
class AssetLine {
  const AssetLine({
    required this.asset,
    required this.convertedValue,
    this.isConversionApproximate = false,
  });

  final AssetEntity asset;

  /// [asset.value] expressed in the base currency.
  final double convertedValue;

  /// True when [convertedValue] fell back 1:1 because an FX rate was missing.
  final bool isConversionApproximate;
}

/// A single liability within a category, paired with its value converted to the
/// base currency.
class LiabilityLine {
  const LiabilityLine({
    required this.liability,
    required this.convertedValue,
    this.isConversionApproximate = false,
  });

  final LiabilityEntity liability;

  /// [liability.value] expressed in the base currency.
  final double convertedValue;

  /// True when [convertedValue] fell back 1:1 because an FX rate was missing.
  final bool isConversionApproximate;
}

/// Pairs each asset with its value converted to [baseCurrency], so the expanded
/// rows and the group total both read in the portfolio's currency.
List<AssetLine> buildAssetLines(
  Iterable<AssetEntity> assets,
  CurrencyConverter converter,
  String baseCurrency,
) => <AssetLine>[
  for (final AssetEntity asset in assets)
    AssetLine(
      asset: asset,
      convertedValue: converter.convert(
        asset.value,
        asset.currency,
        baseCurrency,
      ),
      isConversionApproximate:
          asset.isPriced &&
          !converter.canConvertPair(asset.currency, baseCurrency),
    ),
];

/// Pairs each liability with its value converted to [baseCurrency].
List<LiabilityLine> buildLiabilityLines(
  Iterable<LiabilityEntity> liabilities,
  CurrencyConverter converter,
  String baseCurrency,
) => <LiabilityLine>[
  for (final LiabilityEntity liability in liabilities)
    LiabilityLine(
      liability: liability,
      convertedValue: converter.convert(
        liability.value,
        liability.currency,
        baseCurrency,
      ),
      isConversionApproximate: !converter.canConvertPair(
        liability.currency,
        baseCurrency,
      ),
    ),
];

/// Sum of the already-converted values of [lines].
double sumAssetLines(Iterable<AssetLine> lines) {
  double total = 0;
  for (final AssetLine line in lines) {
    total += line.convertedValue;
  }
  return total;
}

/// Sum of the already-converted values of [lines].
double sumLiabilityLines(Iterable<LiabilityLine> lines) {
  double total = 0;
  for (final LiabilityLine line in lines) {
    total += line.convertedValue;
  }
  return total;
}

/// One collapsible asset category (all assets sharing a type) shown on Home.
class AssetCategoryGroup {
  const AssetCategoryGroup({
    required this.type,
    required this.total,
    required this.baseCurrency,
    required this.items,
  });

  final AssetType type;

  /// Total value of the group, converted to the base currency.
  final double total;
  final String baseCurrency;
  final List<AssetLine> items;
}

/// One collapsible liability category (all liabilities sharing a type).
class LiabilityCategoryGroup {
  const LiabilityCategoryGroup({
    required this.type,
    required this.total,
    required this.baseCurrency,
    required this.items,
  });

  final LiabilityType type;
  final double total;
  final String baseCurrency;
  final List<LiabilityLine> items;
}

/// The secondary line under an asset row: quantity, symbol and, when it differs
/// from the base currency, the asset's own currency. When [hideBalances] is
/// true, quantities are omitted so holding scale cannot be deduced from prices.
String assetSubtitle(
  AssetEntity asset,
  String baseCurrency, {
  String unitsLabel = 'units',
  bool hideBalances = false,
  String Function(String) localize = _identityLabel,
  DateTime? asOf,
}) {
  final HoldingSchedule? schedule = asset.schedule;
  final ScheduleValuation? evaluated = asset.evaluateSchedule(asOf: asOf);
  if (schedule != null && evaluated != null && !evaluated.hasError) {
    final String suffix = currencyNote(asset.currency, baseCurrency);
    switch (schedule.type) {
      case ScheduleType.fixedDeposit:
        final String rate =
            'FD · ${formatInput(evaluated.annualRatePercent ?? 0)}% p.a.';
        final String extra = evaluated.isCompleted
            ? ' · ${localize('Matured')}'
            : (!hideBalances && evaluated.interestOrGain >= 0.5)
            ? ' · +${CurrencyUtil.format(evaluated.interestOrGain, asset.currency)}'
            : '';
        return '$rate$extra$suffix'.trim();
      case ScheduleType.recurringDeposit:
        final String count = evaluated.totalCount != null
            ? '${evaluated.completedCount}/${evaluated.totalCount}'
            : '${evaluated.completedCount}';
        final String core = evaluated.isCompleted
            ? 'RD · ${localize('Matured')}'
            : hideBalances
            ? 'RD · $count'
            : 'RD · ${CurrencyUtil.format(asset.manualValue ?? 0, asset.currency)}${schedule.frequency.shortSuffix} · $count';
        return '$core$suffix'.trim();
      case ScheduleType.sip:
        final String symbol = asset.symbol?.toUpperCase() ?? '';
        if (hideBalances) {
          final String core = symbol.isNotEmpty ? '$symbol · SIP' : 'SIP';
          return '$core$suffix'.trim();
        }
        final String baseQty = formatQuantity(evaluated.baseUnits);
        final String sipPart = evaluated.sipUnits >= 0.01
            ? ' + ${evaluated.sipUnits >= 10 ? evaluated.sipUnits.toStringAsFixed(1) : evaluated.sipUnits.toStringAsFixed(2)} SIP'
            : ' · SIP ${CurrencyUtil.format(schedule.contributionAmount ?? 0, asset.currency)}${schedule.frequency.shortSuffix}';
        final String core = symbol.isNotEmpty
            ? '$baseQty$sipPart × $symbol'
            : '$baseQty$sipPart $unitsLabel';
        return '$core$suffix'.trim();
      case ScheduleType.loanEmi:
        break;
    }
  }
  String core;
  switch (asset.type.valuationMode) {
    case ValuationMode.market:
      final String symbol = asset.symbol?.toUpperCase() ?? '';
      if (hideBalances) {
        core = symbol;
      } else {
        final String qty = asset.quantity == null
            ? '—'
            : formatQuantity(asset.quantity!);
        core = symbol.isNotEmpty ? '$qty × $symbol' : '$qty $unitsLabel';
      }
    case ValuationMode.quantity:
      if (hideBalances) {
        core = '';
      } else {
        final String qty = asset.quantity == null
            ? '—'
            : formatQuantity(asset.quantity!);
        core = '$qty ${asset.type.unitLabel ?? ''}'.trim();
      }
    case ValuationMode.metal:
      core = [
        if (asset.metal != null) localize(asset.metal!.label),
        if (asset.metal?.grades[asset.purity] != null) asset.purity!,
      ].join(' · ');
    case ValuationMode.flat:
      core = '';
  }
  return (core + currencyNote(asset.currency, baseCurrency)).trim();
}

/// The secondary line under a liability row: EMI schedule status and/or
/// non-base currency note.
String liabilitySubtitle(
  LiabilityEntity liability,
  String baseCurrency, {
  bool hideBalances = false,
  String Function(String) localize = _identityLabel,
  DateTime? asOf,
}) {
  final String suffix = currencyNote(liability.currency, baseCurrency);
  final ScheduleValuation? evaluated = liability.evaluateSchedule(asOf: asOf);
  if (evaluated != null && !evaluated.hasError) {
    final String core = evaluated.isCompleted
        ? 'EMI · ${localize('Paid off')}'
        : hideBalances
        ? 'EMI · ${evaluated.remainingCount ?? 0} ${localize('mo left')}'
        : 'EMI ${CurrencyUtil.format(evaluated.monthlyEmi ?? 0, liability.currency)}/mo · ${evaluated.remainingCount ?? 0} ${localize('mo left')}';
    return '$core$suffix'.trim();
  }
  return suffix.trim();
}

String _identityLabel(String label) => label;

String currencyNote(String currency, String baseCurrency) =>
    currency != baseCurrency ? '  ·  $currency' : '';

String formatQuantity(double value) =>
    value % 1.0 == 0.0 ? value.truncate().toString() : value.toString();

/// "1 item" / "N items".
String itemCountLabel(int count) => count == 1 ? '1 item' : '$count items';
