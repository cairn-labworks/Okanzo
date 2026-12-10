import '../../data/local/entity/portfolio_snapshot_entity.dart';

/// How often Okanzo records a new local net-worth snapshot for a portfolio.
enum SnapshotCadence {
  daily('DAILY', 'Daily'),
  weekly('WEEKLY', 'Weekly'),
  monthly('MONTHLY', 'Monthly');

  const SnapshotCadence(this.storageName, this.displayName);

  final String storageName;
  final String displayName;

  /// Returns true when [a] and [b] fall inside the same local snapshot period.
  bool isSamePeriod(DateTime a, DateTime b) {
    final DateTime localA = a.isUtc ? a.toLocal() : a;
    final DateTime localB = b.isUtc ? b.toLocal() : b;
    switch (this) {
      case SnapshotCadence.daily:
        return localA.year == localB.year &&
            localA.month == localB.month &&
            localA.day == localB.day;
      case SnapshotCadence.weekly:
        final DateTime weekA = PortfolioSnapshotEntity.addCalendarDays(
          localA,
          -(localA.weekday - DateTime.monday),
        );
        final DateTime weekB = PortfolioSnapshotEntity.addCalendarDays(
          localB,
          -(localB.weekday - DateTime.monday),
        );
        return weekA.year == weekB.year &&
            weekA.month == weekB.month &&
            weekA.day == weekB.day;
      case SnapshotCadence.monthly:
        return localA.year == localB.year && localA.month == localB.month;
    }
  }

  static SnapshotCadence fromName(String? name) {
    for (final SnapshotCadence cadence in values) {
      if (cadence.storageName == name) return cadence;
    }
    return SnapshotCadence.daily;
  }
}
