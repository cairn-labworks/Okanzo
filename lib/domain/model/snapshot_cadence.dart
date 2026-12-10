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
    final ({String start, String end}) boundsA = periodBounds(a);
    final ({String start, String end}) boundsB = periodBounds(b);
    return boundsA.start == boundsB.start && boundsA.end == boundsB.end;
  }

  /// Inclusive local calendar date bounds (`YYYY-MM-DD`) for the snapshot
  /// period containing [date].
  ({String start, String end}) periodBounds(DateTime date) {
    final DateTime local = date.isUtc ? date.toLocal() : date;
    switch (this) {
      case SnapshotCadence.daily:
        final String day = PortfolioSnapshotEntity.formatLocalDay(local);
        return (start: day, end: day);
      case SnapshotCadence.weekly:
        final DateTime monday = PortfolioSnapshotEntity.addCalendarDays(
          local,
          -(local.weekday - DateTime.monday),
        );
        final DateTime sunday = PortfolioSnapshotEntity.addCalendarDays(
          monday,
          6,
        );
        return (
          start: PortfolioSnapshotEntity.formatLocalDay(monday),
          end: PortfolioSnapshotEntity.formatLocalDay(sunday),
        );
      case SnapshotCadence.monthly:
        final DateTime firstDay = DateTime(local.year, local.month, 1);
        final DateTime lastDay = DateTime(local.year, local.month + 1, 0);
        return (
          start: PortfolioSnapshotEntity.formatLocalDay(firstDay),
          end: PortfolioSnapshotEntity.formatLocalDay(lastDay),
        );
    }
  }

  static SnapshotCadence fromName(String? name) {
    for (final SnapshotCadence cadence in values) {
      if (cadence.storageName == name) return cadence;
    }
    return SnapshotCadence.daily;
  }
}
