/// Serializable snapshot of one or more portfolios for encrypted export/import.
///
/// The JSON shape is byte-compatible with the Android app's Gson output: fields
/// appear in declaration order and null fields are omitted entirely.
class BackupFile {
  const BackupFile({
    this.schema = currentSchema,
    this.app = 'Okanzo',
    required this.exportedAt,
    required this.portfolios,
  });

  factory BackupFile.fromJson(Map<String, Object?> json) => BackupFile(
    schema: (json['schema'] as num?)?.toInt() ?? 0,
    app: json['app'] as String? ?? '',
    exportedAt: (json['exportedAt'] as num?)?.toInt() ?? 0,
    portfolios: (json['portfolios'] as List<Object?>?)
        ?.whereType<Map<String, Object?>>()
        .map(BackupPortfolio.fromJson)
        .toList(growable: false),
  );

  static const int currentSchema = 1;

  final int schema;
  final String app;
  final int exportedAt;
  final List<BackupPortfolio>? portfolios;

  Map<String, Object?> toJson() => <String, Object?>{
    'schema': schema,
    'app': app,
    'exportedAt': exportedAt,
    if (portfolios != null)
      'portfolios': <Object?>[
        for (final BackupPortfolio portfolio in portfolios!) portfolio.toJson(),
      ],
  };
}

class BackupPortfolio {
  const BackupPortfolio({
    required this.name,
    required this.isDefault,
    this.isLocked = false,
    required this.assets,
    required this.liabilities,
    this.snapshots,
  });

  factory BackupPortfolio.fromJson(Map<String, Object?> json) =>
      BackupPortfolio(
        name: json['name'] as String? ?? '',
        isDefault: json['isDefault'] as bool? ?? false,
        isLocked: json['isLocked'] as bool? ?? false,
        assets: (json['assets'] as List<Object?>?)
            ?.whereType<Map<String, Object?>>()
            .map(BackupAsset.fromJson)
            .toList(growable: false),
        liabilities: (json['liabilities'] as List<Object?>?)
            ?.whereType<Map<String, Object?>>()
            .map(BackupLiability.fromJson)
            .toList(growable: false),
        snapshots: (json['snapshots'] as List<Object?>?)
            ?.whereType<Map<String, Object?>>()
            .map(BackupSnapshot.fromJson)
            .toList(growable: false),
      );

  final String name;
  final bool isDefault;
  final bool isLocked;
  final List<BackupAsset>? assets;
  final List<BackupLiability>? liabilities;
  final List<BackupSnapshot>? snapshots;

  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'isDefault': isDefault,
    if (isLocked) 'isLocked': true,
    if (assets != null)
      'assets': <Object?>[
        for (final BackupAsset asset in assets!) asset.toJson(),
      ],
    if (liabilities != null)
      'liabilities': <Object?>[
        for (final BackupLiability liability in liabilities!)
          liability.toJson(),
      ],
    if (snapshots != null && snapshots!.isNotEmpty)
      'snapshots': <Object?>[
        for (final BackupSnapshot snapshot in snapshots!) snapshot.toJson(),
      ],
  };
}

class BackupAsset {
  const BackupAsset({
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
  });

  factory BackupAsset.fromJson(Map<String, Object?> json) => BackupAsset(
    type: json['type'] as String? ?? '',
    name: json['name'] as String? ?? '',
    customName: _nonEmptyText(json['customName']),
    currency: json['currency'] as String? ?? '',
    quantity: (json['quantity'] as num?)?.toDouble(),
    pricePerUnit: (json['pricePerUnit'] as num?)?.toDouble(),
    metal: _nonEmptyText(json['metal']),
    purity: _nonEmptyText(json['purity']),
    customPrice: json['customPrice'] as bool? ?? false,
    useTotalValue: json['useTotalValue'] as bool? ?? false,
    symbol: json['symbol'] as String?,
    lastPrice: (json['lastPrice'] as num?)?.toDouble(),
    lastPriceTimestamp: (json['lastPriceTimestamp'] as num?)?.toInt(),
    manualValue: (json['manualValue'] as num?)?.toDouble(),
    schedule: json['schedule'] is Map<String, Object?>
        ? json['schedule']! as Map<String, Object?>
        : null,
    notes: json['notes'] as String?,
    position: (json['position'] as num?)?.toInt() ?? 0,
  );

  final String type;
  final String name;
  final String? customName;
  final String currency;
  final double? quantity;
  final double? pricePerUnit;
  final String? metal;
  final String? purity;
  final bool customPrice;
  final bool useTotalValue;
  final String? symbol;
  final double? lastPrice;
  final int? lastPriceTimestamp;
  final double? manualValue;
  final Map<String, Object?>? schedule;
  final String? notes;
  final int position;

  Map<String, Object?> toJson() => <String, Object?>{
    'type': type,
    'name': name,
    if (customName != null) 'customName': customName,
    'currency': currency,
    if (quantity != null) 'quantity': quantity,
    if (pricePerUnit != null) 'pricePerUnit': pricePerUnit,
    if (metal != null) 'metal': metal,
    if (purity != null) 'purity': purity,
    if (customPrice) 'customPrice': true,
    if (useTotalValue) 'useTotalValue': true,
    if (symbol != null) 'symbol': symbol,
    if (lastPrice != null) 'lastPrice': lastPrice,
    if (lastPriceTimestamp != null) 'lastPriceTimestamp': lastPriceTimestamp,
    if (manualValue != null) 'manualValue': manualValue,
    if (schedule != null) 'schedule': schedule,
    if (notes != null) 'notes': notes,
    'position': position,
  };

  static String? _nonEmptyText(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
}

class BackupLiability {
  const BackupLiability({
    required this.type,
    required this.name,
    required this.currency,
    required this.amount,
    this.schedule,
    this.notes,
    this.position = 0,
  });

  factory BackupLiability.fromJson(Map<String, Object?> json) =>
      BackupLiability(
        type: json['type'] as String? ?? '',
        name: json['name'] as String? ?? '',
        currency: json['currency'] as String? ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
        schedule: json['schedule'] is Map<String, Object?>
            ? json['schedule']! as Map<String, Object?>
            : null,
        notes: json['notes'] as String?,
        position: (json['position'] as num?)?.toInt() ?? 0,
      );

  final String type;
  final String name;
  final String currency;
  final double amount;
  final Map<String, Object?>? schedule;
  final String? notes;
  final int position;

  Map<String, Object?> toJson() => <String, Object?>{
    'type': type,
    'name': name,
    'currency': currency,
    'amount': amount,
    if (schedule != null) 'schedule': schedule,
    if (notes != null) 'notes': notes,
    'position': position,
  };
}

class BackupSnapshot {
  const BackupSnapshot({
    required this.snapshotDate,
    required this.totalAssets,
    required this.totalLiabilities,
    required this.netWorth,
    required this.baseCurrency,
    this.updatedAt,
  });

  factory BackupSnapshot.fromJson(Map<String, Object?> json) {
    final Object? rawDate = json['snapshotDate'];
    final Object? rawAssets = json['totalAssets'];
    final Object? rawLiabilities = json['totalLiabilities'];
    final Object? rawNetWorth = json['netWorth'];
    final Object? rawCurrency = json['baseCurrency'];
    final Object? rawUpdatedAt = json['updatedAt'];
    return BackupSnapshot(
      snapshotDate: rawDate is String ? rawDate : '',
      totalAssets: rawAssets is num ? rawAssets.toDouble() : double.nan,
      totalLiabilities: rawLiabilities is num
          ? rawLiabilities.toDouble()
          : double.nan,
      netWorth: rawNetWorth is num ? rawNetWorth.toDouble() : double.nan,
      baseCurrency: rawCurrency is String ? rawCurrency : '',
      updatedAt: rawUpdatedAt is num ? rawUpdatedAt.toInt() : null,
    );
  }

  final String snapshotDate;
  final double totalAssets;
  final double totalLiabilities;
  final double netWorth;
  final String baseCurrency;
  final int? updatedAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'snapshotDate': snapshotDate,
    'totalAssets': totalAssets,
    'totalLiabilities': totalLiabilities,
    'netWorth': netWorth,
    'baseCurrency': baseCurrency,
    if (updatedAt != null) 'updatedAt': updatedAt,
  };
}

/// Counts of everything created by an import.
class ImportResult {
  const ImportResult({
    required this.portfolios,
    required this.assets,
    required this.liabilities,
    this.snapshots = 0,
  });

  final int portfolios;
  final int assets;
  final int liabilities;
  final int snapshots;
}
