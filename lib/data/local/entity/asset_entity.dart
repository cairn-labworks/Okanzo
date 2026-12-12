import '../../../domain/model/asset_type.dart';
import '../../../domain/model/holding_schedule.dart';
import '../../../domain/model/precious_metal.dart';

/// A single holding inside a portfolio.
class AssetEntity {
  const AssetEntity({
    this.id = 0,
    required this.portfolioId,
    required this.type,
    required this.name,
    this.customName,
    required this.currency,
    this.quantity,
    this.pricePerUnit,
    this.metal,
    this.purity,
    this.customPrice = false,
    this.useTotalValue = false,
    this.symbol,
    this.lastPrice,
    this.lastPriceTimestamp,
    this.manualValue,
    this.schedule,
    this.notes,
    this.position = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  factory AssetEntity.fromMap(Map<String, Object?> map) => AssetEntity(
    id: map['id'] as int,
    portfolioId: map['portfolioId'] as int,
    type: AssetType.fromName(map['type'] as String?),
    name: map['name'] as String,
    customName: _nonEmptyText(map['customName']),
    currency: map['currency'] as String,
    quantity: (map['quantity'] as num?)?.toDouble(),
    pricePerUnit: (map['pricePerUnit'] as num?)?.toDouble(),
    metal: PreciousMetal.fromName(map['metal']),
    purity: map['purity'] as String?,
    customPrice: map['customPrice'] == 1,
    useTotalValue: map['useTotalValue'] == 1,
    symbol: map['symbol'] as String?,
    lastPrice: (map['lastPrice'] as num?)?.toDouble(),
    lastPriceTimestamp: map['lastPriceTimestamp'] as int?,
    manualValue: (map['manualValue'] as num?)?.toDouble(),
    schedule: HoldingSchedule.tryFromJsonString(map['scheduleJson']),
    notes: map['notes'] as String?,
    position: map['position'] as int? ?? 0,
    createdAt: map['createdAt'] as int,
    updatedAt: map['updatedAt'] as int,
  );

  final int id;
  final int portfolioId;
  final AssetType type;
  final String name;

  /// Optional user-provided display label for market-linked holdings.
  final String? customName;
  final String currency;

  /// Units held (shares, coins, grams). Used by market and quantity valuation.
  final double? quantity;

  /// Manually entered price per unit (e.g. gold). Used by quantity valuation.
  final double? pricePerUnit;
  final PreciousMetal? metal;
  final String? purity;
  final bool customPrice;
  final bool useTotalValue;

  /// Ticker / market symbol (e.g. AAPL, BTC-USD). Used by market valuation.
  final String? symbol;

  /// Last fetched market price per unit, in [currency].
  final double? lastPrice;

  /// Epoch millis when [lastPrice] was fetched.
  final int? lastPriceTimestamp;

  /// Flat total value (e.g. cash, property), FD principal, or RD installment.
  final double? manualValue;

  /// Optional time-based schedule (Fixed Deposit, Recurring Deposit, or SIP).
  final HoldingSchedule? schedule;
  final String? notes;

  /// User-defined sort order within this asset's type. Lower shows first.
  final int position;
  final int createdAt;
  final int updatedAt;

  PreciousMetal? get displayedMetal => type == AssetType.gold
      ? PreciousMetal.gold
      : type == AssetType.metals
      ? metal
      : null;

  double? get metalRate => customPrice ? pricePerUnit : lastPrice;

  bool get canRefreshMetalPrice =>
      type == AssetType.metals &&
      !customPrice &&
      !useTotalValue &&
      metal?.ticker != null &&
      metal?.grades[purity] != null;

  bool get isPriced {
    if (type != AssetType.metals) {
      return !type.requiresQuote || lastPrice != null;
    }
    if (useTotalValue) {
      return manualValue != null && manualValue!.isFinite && manualValue! > 0;
    }
    final rate = metalRate;
    return metal != null &&
        (!metal!.hasPurity || metal!.grades[purity] != null) &&
        rate != null &&
        rate.isFinite &&
        rate > 0;
  }

  /// Name shown in lists: [customName] overrides [name] when set.
  String get displayName {
    final String? custom = _nonEmptyText(customName);
    if (custom != null) return custom;
    final String? base = _nonEmptyText(name);
    if (base != null) return base;
    return symbol?.trim().toUpperCase() ?? '';
  }

  /// Evaluates the attached [schedule] as of [asOf], or returns null when this
  /// asset uses simple manual/market valuation without a schedule.
  ScheduleValuation? evaluateSchedule({DateTime? asOf}) {
    final HoldingSchedule? active = schedule;
    if (active == null) return null;
    if (type == AssetType.bankDeposit &&
        active.type == ScheduleType.fixedDeposit) {
      return ScheduleCalculator.evaluateFixedDeposit(
        principal: manualValue ?? 0.0,
        schedule: active,
        asOf: asOf,
      );
    }
    if (type == AssetType.bankDeposit &&
        active.type == ScheduleType.recurringDeposit) {
      return ScheduleCalculator.evaluateRecurringDeposit(
        installmentAmount: manualValue ?? 0.0,
        schedule: active,
        asOf: asOf,
      );
    }
    if ((type == AssetType.stock || type == AssetType.mutualFund) &&
        active.type == ScheduleType.sip) {
      return ScheduleCalculator.evaluateSip(
        baseUnits: quantity ?? 0.0,
        currentPrice: lastPrice,
        schedule: active,
        asOf: asOf,
      );
    }
    return null;
  }

  /// The asset's total value as of [asOf], expressed in its own [currency].
  double valueAt(DateTime asOf) {
    final ScheduleValuation? evaluated = evaluateSchedule(asOf: asOf);
    if (evaluated != null && !evaluated.hasError) {
      return evaluated.currentValue;
    }
    switch (type.valuationMode) {
      case ValuationMode.market:
        return (quantity ?? 0.0) * (lastPrice ?? 0.0);
      case ValuationMode.metal:
        return !isPriced
            ? 0.0
            : useTotalValue
            ? manualValue!
            : (quantity ?? 0.0) * metalRate!;
      case ValuationMode.quantity:
        return (quantity ?? 0.0) * (pricePerUnit ?? 0.0);
      case ValuationMode.flat:
        return manualValue ?? 0.0;
    }
  }

  /// The asset's total value expressed in its own [currency].
  double get value => valueAt(DateTime.now());

  Map<String, Object?> toMap({bool includeId = true}) => <String, Object?>{
    if (includeId && id != 0) 'id': id,
    'portfolioId': portfolioId,
    'type': type.storageName,
    'name': name,
    'customName': customName,
    'currency': currency,
    'quantity': quantity,
    'pricePerUnit': pricePerUnit,
    'metal': metal?.name,
    'purity': purity,
    'customPrice': customPrice ? 1 : 0,
    'useTotalValue': useTotalValue ? 1 : 0,
    'symbol': symbol,
    'lastPrice': lastPrice,
    'lastPriceTimestamp': lastPriceTimestamp,
    'manualValue': manualValue,
    'scheduleJson': schedule?.toJsonString(),
    'notes': notes,
    'position': position,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  AssetEntity copyWith({
    int? id,
    int? portfolioId,
    AssetType? type,
    String? name,
    String? customName,
    bool clearCustomName = false,
    String? currency,
    double? quantity,
    double? pricePerUnit,
    bool? customPrice,
    bool? useTotalValue,
    String? symbol,
    double? lastPrice,
    int? lastPriceTimestamp,
    double? manualValue,
    HoldingSchedule? schedule,
    bool clearSchedule = false,
    String? notes,
    int? position,
    int? createdAt,
    int? updatedAt,
  }) => AssetEntity(
    id: id ?? this.id,
    portfolioId: portfolioId ?? this.portfolioId,
    type: type ?? this.type,
    name: name ?? this.name,
    customName: clearCustomName ? null : (customName ?? this.customName),
    currency: currency ?? this.currency,
    quantity: quantity ?? this.quantity,
    pricePerUnit: pricePerUnit ?? this.pricePerUnit,
    metal: metal,
    purity: purity,
    customPrice: customPrice ?? this.customPrice,
    useTotalValue: useTotalValue ?? this.useTotalValue,
    symbol: symbol ?? this.symbol,
    lastPrice: lastPrice ?? this.lastPrice,
    lastPriceTimestamp: lastPriceTimestamp ?? this.lastPriceTimestamp,
    manualValue: manualValue ?? this.manualValue,
    schedule: clearSchedule ? null : (schedule ?? this.schedule),
    notes: notes ?? this.notes,
    position: position ?? this.position,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  static String? _nonEmptyText(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
}
