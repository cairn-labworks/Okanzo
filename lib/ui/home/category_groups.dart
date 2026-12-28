import '../../data/local/entity/asset_entity.dart';
import '../../data/local/entity/liability_entity.dart';
import '../../data/repository/currency_converter.dart';
import '../../domain/model/asset_type.dart';
import '../../domain/model/holding_schedule.dart';
import '../../domain/model/liability_type.dart';
import '../../util/currency_util.dart';
import '../schedule/schedule_copy.dart';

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

/// The secondary line under an asset row: where its schedule stands, or its
/// quantity and symbol, and the asset's own currency when that differs from the
/// base currency. When [hideBalances] is true, money and quantities are left out
/// so holding scale cannot be deduced from prices.
String assetSubtitle(
  AssetEntity asset,
  String baseCurrency, {
  String unitsLabel = 'units',
  bool hideBalances = false,
  String Function(String) localize = _identityLabel,
  DateTime? asOf,
}) {
  String marketUnits(String units) {
    final String symbol = asset.symbol?.toUpperCase() ?? '';
    if (hideBalances) return symbol;
    return symbol.isNotEmpty ? '$units × $symbol' : '$units $unitsLabel';
  }

  final ScheduleValuation? valuation = asset.evaluateSchedule(asOf: asOf);
  final String core;
  if (valuation != null && !valuation.hasError) {
    core = _scheduleStatus(
      valuation,
      currency: asset.currency,
      units: valuation.type == ScheduleType.sip
          ? marketUnits(scheduleUnits(valuation.totalUnits))
          : '',
      hideBalances: hideBalances,
      localize: localize,
    );
  } else {
    switch (asset.type.valuationMode) {
      case ValuationMode.market:
        core = marketUnits(
          asset.quantity == null ? '—' : formatQuantity(asset.quantity!),
        );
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
  }
  return (core + currencyNote(asset.currency, baseCurrency)).trim();
}

/// The secondary line under a liability row: where its repayment stands and/or
/// non-base currency note.
String liabilitySubtitle(
  LiabilityEntity liability,
  String baseCurrency, {
  bool hideBalances = false,
  String Function(String) localize = _identityLabel,
  DateTime? asOf,
}) {
  final ScheduleValuation? valuation = liability.evaluateSchedule(asOf: asOf);
  final String core = valuation == null || valuation.hasError
      ? ''
      : _scheduleStatus(
          valuation,
          currency: liability.currency,
          hideBalances: hideBalances,
          localize: localize,
        );
  return (core + currencyNote(liability.currency, baseCurrency)).trim();
}

/// Where a schedule stands, short enough for a phone. [units] says what a SIP
/// holding consists of.
String _scheduleStatus(
  ScheduleValuation valuation, {
  required String currency,
  String units = '',
  required bool hideBalances,
  required String Function(String) localize,
}) {
  final bool finished = valuation.isCompleted;
  switch (valuation.type) {
    case ScheduleType.fixedDeposit:
      final double interest = valuation.interestOrGain;
      return joinFacts(<String>[
        localize('FD'),
        scheduleRate(valuation.annualRatePercent ?? 0, localize),
        if (finished)
          localize('Matured')
        else if (!hideBalances && interest >= 0.5)
          '+${CurrencyUtil.format(interest, currency)}',
      ]);
    case ScheduleType.recurringDeposit:
      return joinFacts(<String>[
        localize('RD'),
        finished ? localize('Matured') : installmentsPaid(valuation, localize),
      ]);
    case ScheduleType.sip:
      return joinFacts(<String>[
        if (units.isNotEmpty) units,
        localize('SIP'),
        if (finished) localize('Completed'),
      ]);
    case ScheduleType.loanEmi:
      return finished
          ? localize('Paid off')
          : monthsLeft(valuation.remainingCount ?? 0, localize);
  }
}

String _identityLabel(String label) => label;

String currencyNote(String currency, String baseCurrency) =>
    currency != baseCurrency ? '  ·  $currency' : '';

String formatQuantity(double value) =>
    value % 1.0 == 0.0 ? value.truncate().toString() : value.toString();

/// "1 item" / "N items".
String itemCountLabel(int count) => count == 1 ? '1 item' : '$count items';
