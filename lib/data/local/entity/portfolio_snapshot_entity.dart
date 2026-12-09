/// A daily local snapshot of a portfolio's total assets, total liabilities,
/// and net worth in the base currency active when the snapshot was captured.
class PortfolioSnapshotEntity {
  const PortfolioSnapshotEntity({
    this.id = 0,
    required this.portfolioId,
    required this.snapshotDate,
    required this.totalAssets,
    required this.totalLiabilities,
    required this.netWorth,
    required this.baseCurrency,
    required this.updatedAt,
  });

  factory PortfolioSnapshotEntity.fromMap(Map<String, Object?> map) =>
      PortfolioSnapshotEntity(
        id: map['id'] as int? ?? 0,
        portfolioId: map['portfolioId'] as int,
        snapshotDate: map['snapshotDate'] as String,
        totalAssets: (map['totalAssets'] as num).toDouble(),
        totalLiabilities: (map['totalLiabilities'] as num).toDouble(),
        netWorth: (map['netWorth'] as num).toDouble(),
        baseCurrency: map['baseCurrency'] as String,
        updatedAt: map['updatedAt'] as int,
      );

  static final RegExp _isoDayPattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  final int id;
  final int portfolioId;

  /// Local calendar day bucket (`YYYY-MM-DD`), ensuring repeated opens or edits
  /// on the same day upsert cleanly rather than duplicating entries.
  final String snapshotDate;
  final double totalAssets;
  final double totalLiabilities;
  final double netWorth;
  final String baseCurrency;
  final int updatedAt;

  /// Formats [date] as a local calendar day key (`YYYY-MM-DD`).
  static String formatLocalDay(DateTime date) {
    final DateTime local = date.isUtc ? date.toLocal() : date;
    final String y = local.year.toString().padLeft(4, '0');
    final String m = local.month.toString().padLeft(2, '0');
    final String d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Parses a strict `YYYY-MM-DD` key into a local midnight [DateTime], or
  /// returns null if the string is malformed or represents an impossible date.
  static DateTime? parseLocalDay(String value) {
    final RegExpMatch? match = _isoDayPattern.firstMatch(value.trim());
    if (match == null) return null;
    final int year = int.parse(match.group(1)!);
    final int month = int.parse(match.group(2)!);
    final int day = int.parse(match.group(3)!);
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final DateTime parsed = DateTime(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      return null;
    }
    return parsed;
  }

  /// Exact calendar days from [start] to [end], immune to DST transitions.
  static int calendarDaysBetween(DateTime start, DateTime end) =>
      DateTime.utc(end.year, end.month, end.day)
          .difference(DateTime.utc(start.year, start.month, start.day))
          .inDays;

  /// Adds [days] calendar days to [date] without DST hour drift.
  static DateTime addCalendarDays(DateTime date, int days) {
    final DateTime shifted = DateTime.utc(
      date.year,
      date.month,
      date.day,
    ).add(Duration(days: days));
    return DateTime(shifted.year, shifted.month, shifted.day);
  }

  Map<String, Object?> toMap({bool includeId = true}) => <String, Object?>{
    if (includeId && id != 0) 'id': id,
    'portfolioId': portfolioId,
    'snapshotDate': snapshotDate,
    'totalAssets': totalAssets,
    'totalLiabilities': totalLiabilities,
    'netWorth': netWorth,
    'baseCurrency': baseCurrency,
    'updatedAt': updatedAt,
  };

  PortfolioSnapshotEntity copyWith({
    int? id,
    int? portfolioId,
    String? snapshotDate,
    double? totalAssets,
    double? totalLiabilities,
    double? netWorth,
    String? baseCurrency,
    int? updatedAt,
  }) => PortfolioSnapshotEntity(
    id: id ?? this.id,
    portfolioId: portfolioId ?? this.portfolioId,
    snapshotDate: snapshotDate ?? this.snapshotDate,
    totalAssets: totalAssets ?? this.totalAssets,
    totalLiabilities: totalLiabilities ?? this.totalLiabilities,
    netWorth: netWorth ?? this.netWorth,
    baseCurrency: baseCurrency ?? this.baseCurrency,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PortfolioSnapshotEntity &&
          other.id == id &&
          other.portfolioId == portfolioId &&
          other.snapshotDate == snapshotDate &&
          other.totalAssets == totalAssets &&
          other.totalLiabilities == totalLiabilities &&
          other.netWorth == netWorth &&
          other.baseCurrency == baseCurrency &&
          other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(
    id,
    portfolioId,
    snapshotDate,
    totalAssets,
    totalLiabilities,
    netWorth,
    baseCurrency,
    updatedAt,
  );
}
