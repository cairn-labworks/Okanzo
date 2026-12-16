import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../../domain/model/asset_type.dart';
import '../app_database.dart';
import '../entity/asset_entity.dart';

class AssetDao {
  const AssetDao(this._database);

  final AppDatabase _database;

  Database get _db => _database.db;

  Stream<List<AssetEntity>> observeForPortfolio(int portfolioId) =>
      _database.watch(<String>{
        Tables.assets,
      }, () => getForPortfolioOrdered(portfolioId));

  Stream<AssetEntity?> observeById(int id) =>
      _database.watch(<String>{Tables.assets}, () => getById(id));

  Future<List<AssetEntity>> getForPortfolioOrdered(int portfolioId) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.assets,
      where: 'portfolioId = ?',
      whereArgs: <Object?>[portfolioId],
      orderBy: 'position ASC, updatedAt DESC',
    );
    return rows.map(AssetEntity.fromMap).toList(growable: false);
  }

  Future<List<AssetEntity>> getForPortfolio(int portfolioId) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.assets,
      where: 'portfolioId = ?',
      whereArgs: <Object?>[portfolioId],
    );
    return rows.map(AssetEntity.fromMap).toList(growable: false);
  }

  Future<AssetEntity?> getById(int id) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.assets,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
    return rows.isEmpty ? null : AssetEntity.fromMap(rows.first);
  }

  Future<int> insert(AssetEntity asset) async {
    final int id = await _db.insert(
      Tables.assets,
      asset.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _notify();
    return id;
  }

  Future<void> update(AssetEntity asset) async {
    await _db.update(
      Tables.assets,
      asset.toMap(),
      where: 'id = ?',
      whereArgs: <Object?>[asset.id],
    );
    _notify();
  }

  Future<void> deleteById(int id) async {
    await _db.delete(Tables.assets, where: 'id = ?', whereArgs: <Object?>[id]);
    _notify();
  }

  Future<void> updatePrice(
    int id,
    double price,
    int timestamp, {
    String? currency,
    String? name,
    String? scheduleJson,
    String? expectedScheduleJson,
  }) async {
    final Map<String, Object?> values = <String, Object?>{
      'lastPrice': price,
      'lastPriceTimestamp': timestamp,
      'updatedAt': timestamp,
      if (currency != null && currency.isNotEmpty) 'currency': currency,
      if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      if (scheduleJson != null && expectedScheduleJson == null)
        'scheduleJson': scheduleJson,
    };
    if (scheduleJson != null && expectedScheduleJson != null) {
      await _db.transaction((Transaction txn) async {
        await txn.update(
          Tables.assets,
          values,
          where: 'id = ?',
          whereArgs: <Object?>[id],
        );
        await txn.update(
          Tables.assets,
          <String, Object?>{'scheduleJson': scheduleJson},
          where: 'id = ? AND scheduleJson = ?',
          whereArgs: <Object?>[id, expectedScheduleJson],
        );
      });
    } else {
      await _db.update(
        Tables.assets,
        values,
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
    }
    _notify();
  }

  /// Updates multiple asset prices in a single transaction and notifies once.
  Future<int> updatePrices(
    List<
      ({
        int id,
        double price,
        int timestamp,
        String? currency,
        String? name,
        String? scheduleJson,
      })
    >
    updates, {
    Map<int, AssetEntity> expectedMetals = const {},
    Map<int, String?> expectedSchedules = const {},
  }) async {
    if (updates.isEmpty) return 0;
    final int changed = await _db.transaction((Transaction txn) async {
      final Batch batch = txn.batch();
      final List<bool> isPrimaryOp = <bool>[];
      for (final ({
            int id,
            double price,
            int timestamp,
            String? currency,
            String? name,
            String? scheduleJson,
          })
          update
          in updates) {
        final AssetEntity? expected = expectedMetals[update.id];
        final bool guardSchedule =
            update.scheduleJson != null &&
            expectedSchedules.containsKey(update.id);
        batch.update(
          Tables.assets,
          <String, Object?>{
            'lastPrice': update.price,
            'lastPriceTimestamp': update.timestamp,
            'updatedAt': update.timestamp,
            if (update.currency != null && update.currency!.isNotEmpty)
              'currency': update.currency,
            if (update.name != null && update.name!.trim().isNotEmpty)
              'name': update.name!.trim(),
            if (update.scheduleJson != null && !guardSchedule)
              'scheduleJson': update.scheduleJson,
          },
          where: expected == null ? 'id = ?' : 'id = ? AND type = ? AND metal = ? AND purity = ? AND currency = ? AND customPrice = ? AND useTotalValue = ?',
          whereArgs: <Object?>[
            update.id,
            if (expected != null) ...[
              expected.type.storageName,
              expected.metal?.name,
              expected.purity,
              expected.currency,
              expected.customPrice ? 1 : 0,
              expected.useTotalValue ? 1 : 0,
            ],
          ],
        );
        isPrimaryOp.add(true);
        if (guardSchedule) {
          final String? expectedSchedule = expectedSchedules[update.id];
          batch.update(
            Tables.assets,
            <String, Object?>{'scheduleJson': update.scheduleJson},
            where: expectedSchedule == null
                ? 'id = ? AND scheduleJson IS NULL'
                : 'id = ? AND scheduleJson = ?',
            whereArgs: <Object?>[update.id, ?expectedSchedule],
          );
          isPrimaryOp.add(false);
        }
      }
      final List<Object?> results = await batch.commit();
      int rows = 0;
      for (int i = 0; i < results.length; i++) {
        if (isPrimaryOp[i] && results[i] is int) rows += results[i]! as int;
      }
      return rows;
    });
    if (changed > 0) _notify();
    return changed;
  }

  Future<int> maxPosition(int portfolioId, AssetType type) async =>
      Sqflite.firstIntValue(
        await _db.rawQuery(
          'SELECT COALESCE(MAX(position), -1) FROM ${Tables.assets} '
          'WHERE portfolioId = ? AND type IN (?, ?)',
          <Object?>[
            portfolioId,
            type.displayCategory.storageName,
            type.displayCategory == AssetType.metals
                ? AssetType.gold.storageName
                : type.storageName,
          ],
        ),
      ) ??
      -1;

  /// Persists a new order for the given asset ids (index becomes position).
  Future<void> updatePositions(List<int> orderedIds) async {
    if (orderedIds.isEmpty) return;
    await _db.transaction((Transaction txn) async {
      final Batch batch = txn.batch();
      for (int index = 0; index < orderedIds.length; index++) {
        batch.rawUpdate(
          'UPDATE ${Tables.assets} SET position = ? WHERE id = ?',
          <Object?>[index, orderedIds[index]],
        );
      }
      await batch.commit(noResult: true);
    });
    _notify();
  }

  void _notify() => _database.notify(<String>{Tables.assets});
}
