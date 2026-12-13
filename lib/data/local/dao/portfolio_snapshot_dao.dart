import 'package:sqflite_sqlcipher/sqflite.dart';

import '../app_database.dart';
import '../entity/portfolio_snapshot_entity.dart';

class PortfolioSnapshotDao {
  const PortfolioSnapshotDao(this._database);

  final AppDatabase _database;

  Database get _db => _database.db;

  Stream<List<PortfolioSnapshotEntity>> observeForPortfolio(int portfolioId) =>
      _database.watch(<String>{
        Tables.portfolioSnapshots,
      }, () => getForPortfolio(portfolioId));

  Future<List<PortfolioSnapshotEntity>> getForPortfolio(int portfolioId) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.portfolioSnapshots,
      where: 'portfolioId = ?',
      whereArgs: <Object?>[portfolioId],
      orderBy: 'snapshotDate ASC',
    );
    return rows.map(PortfolioSnapshotEntity.fromMap).toList(growable: false);
  }

  Future<PortfolioSnapshotEntity?> getForPortfolioOnDate(
    int portfolioId,
    String snapshotDate,
  ) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.portfolioSnapshots,
      where: 'portfolioId = ? AND snapshotDate = ?',
      whereArgs: <Object?>[portfolioId, snapshotDate],
      limit: 1,
    );
    return rows.isEmpty ? null : PortfolioSnapshotEntity.fromMap(rows.first);
  }

  Future<PortfolioSnapshotEntity?> getLatestForPortfolio(
    int portfolioId,
  ) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.portfolioSnapshots,
      where: 'portfolioId = ?',
      whereArgs: <Object?>[portfolioId],
      orderBy: 'snapshotDate DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : PortfolioSnapshotEntity.fromMap(rows.first);
  }

  Future<bool> hasInDateRange(
    int portfolioId,
    String startDate,
    String endDate,
  ) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.portfolioSnapshots,
      columns: const <String>['id'],
      where: 'portfolioId = ? AND snapshotDate >= ? AND snapshotDate <= ?',
      whereArgs: <Object?>[portfolioId, startDate, endDate],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<bool> hasAnyForPortfolio(int portfolioId) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.portfolioSnapshots,
      columns: const <String>['id'],
      where: 'portfolioId = ?',
      whereArgs: <Object?>[portfolioId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Stream<bool> observeHasAny() =>
      _database.watch(<String>{Tables.portfolioSnapshots}, hasAny);

  Future<bool> hasAny() async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.portfolioSnapshots,
      columns: const <String>['id'],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<int> deleteAll() async {
    final int deleted = await _db.delete(Tables.portfolioSnapshots);
    if (deleted > 0) _notify();
    return deleted;
  }

  /// Inserts or replaces the daily bucket for `(portfolioId, snapshotDate)`.
  Future<void> upsert(PortfolioSnapshotEntity snapshot) async {
    await _db.rawInsert(
      'INSERT INTO ${Tables.portfolioSnapshots} '
      '(portfolioId, snapshotDate, totalAssets, totalLiabilities, '
      'netWorth, baseCurrency, updatedAt) '
      'VALUES (?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(portfolioId, snapshotDate) DO UPDATE SET '
      'totalAssets = excluded.totalAssets, '
      'totalLiabilities = excluded.totalLiabilities, '
      'netWorth = excluded.netWorth, '
      'baseCurrency = excluded.baseCurrency, '
      'updatedAt = excluded.updatedAt',
      <Object?>[
        snapshot.portfolioId,
        snapshot.snapshotDate,
        snapshot.totalAssets,
        snapshot.totalLiabilities,
        snapshot.netWorth,
        snapshot.baseCurrency,
        snapshot.updatedAt,
      ],
    );
    _notify();
  }

  void _notify() => _database.notify(<String>{Tables.portfolioSnapshots});
}
