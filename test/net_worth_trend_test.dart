import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:okanzo/data/backup/backup_mapper.dart';
import 'package:okanzo/data/backup/backup_models.dart';
import 'package:okanzo/data/backup/backup_repository.dart';
import 'package:okanzo/data/local/app_database.dart';
import 'package:okanzo/data/local/dao/asset_dao.dart';
import 'package:okanzo/data/local/dao/liability_dao.dart';
import 'package:okanzo/data/local/dao/portfolio_dao.dart';
import 'package:okanzo/data/local/dao/portfolio_snapshot_dao.dart';
import 'package:okanzo/data/local/entity/asset_entity.dart';
import 'package:okanzo/data/local/entity/liability_entity.dart';
import 'package:okanzo/data/local/entity/portfolio_entity.dart';
import 'package:okanzo/data/local/entity/portfolio_snapshot_entity.dart';
import 'package:okanzo/data/remote/api_client.dart';
import 'package:okanzo/data/remote/fx/fx_api.dart';
import 'package:okanzo/data/remote/stock/chart_response.dart';
import 'package:okanzo/data/remote/stock/stock_price_service.dart';
import 'package:okanzo/data/repository/asset_repository.dart';
import 'package:okanzo/data/repository/currency_converter.dart';
import 'package:okanzo/data/repository/fx_repository.dart';
import 'package:okanzo/data/repository/liability_repository.dart';
import 'package:okanzo/data/repository/portfolio_repository.dart';
import 'package:okanzo/data/repository/portfolio_snapshot_repository.dart';
import 'package:okanzo/data/repository/settings_repository.dart';
import 'package:okanzo/data/security/backup_crypto.dart';
import 'package:okanzo/di/app_container.dart';
import 'package:okanzo/domain/model/app_theme.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/domain/model/liability_type.dart';
import 'package:okanzo/domain/model/net_worth_trend.dart';
import 'package:okanzo/domain/model/release_notes.dart';
import 'package:okanzo/domain/model/snapshot_cadence.dart';
import 'package:okanzo/l10n/app_localizations.dart';
import 'package:okanzo/ui/components/net_worth_trend_card.dart';
import 'package:okanzo/ui/navigation/app_shell.dart';
import 'package:okanzo/ui/settings/settings_screen.dart';
import 'package:okanzo/ui/theme/colors.dart';
import 'package:okanzo/ui/theme/theme.dart';
import 'package:okanzo/util/app_lock_coordinator.dart';
import 'package:okanzo/util/biometric_authenticator.dart';
import 'package:okanzo/util/currency_util.dart';
import 'package:okanzo/util/result.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'helpers/fake_biometric_authenticator.dart';
import 'helpers/fake_snapshot_repository.dart';
import 'helpers/fx_test_helpers.dart';

class _RecordingDb extends Fake implements Database {
  _RecordingDb({required this.userVersion});

  int userVersion;
  final List<String> executed = <String>[];
  final List<({String sql, List<Object?>? args})> rawInserts =
      <({String sql, List<Object?>? args})>[];
  final List<PortfolioEntity> portfolios = <PortfolioEntity>[];
  final List<AssetEntity> assets = <AssetEntity>[];
  final List<LiabilityEntity> liabilities = <LiabilityEntity>[];
  final List<PortfolioSnapshotEntity> snapshots = <PortfolioSnapshotEntity>[];
  int _nextPortfolioId = 1;
  int _nextAssetId = 1;
  int _nextLiabilityId = 1;
  int _nextSnapshotId = 1;

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    executed.add(sql);
    final RegExpMatch? setVer = RegExp(
      r'PRAGMA\s+user_version\s*=\s*(\d+)',
      caseSensitive: false,
    ).firstMatch(sql);
    if (setVer != null) {
      userVersion = int.parse(setVer.group(1)!);
    }
  }

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async {
    if (sql.toUpperCase().contains('PRAGMA USER_VERSION')) {
      return <Map<String, Object?>>[
        <String, Object?>{'user_version': userVersion},
      ];
    }
    if (sql.toUpperCase().contains('PRAGMA JOURNAL_MODE')) {
      return const <Map<String, Object?>>[
        <String, Object?>{'journal_mode': 'wal'},
      ];
    }
    return const <Map<String, Object?>>[];
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    if (table == Tables.portfolios) {
      Iterable<PortfolioEntity> rows = portfolios;
      if (where == 'id = ?' && whereArgs != null) {
        rows = rows.where((PortfolioEntity p) => p.id == whereArgs.first);
      }
      return rows.map((PortfolioEntity p) => p.toMap()).toList();
    }
    if (table == Tables.assets) {
      Iterable<AssetEntity> rows = assets;
      if (where == 'portfolioId = ?' && whereArgs != null) {
        rows = rows.where((AssetEntity a) => a.portfolioId == whereArgs.first);
      }
      return rows.map((AssetEntity a) => a.toMap()).toList();
    }
    if (table == Tables.liabilities) {
      Iterable<LiabilityEntity> rows = liabilities;
      if (where == 'portfolioId = ?' && whereArgs != null) {
        rows = rows.where(
          (LiabilityEntity l) => l.portfolioId == whereArgs.first,
        );
      }
      return rows.map((LiabilityEntity l) => l.toMap()).toList();
    }
    if (table == Tables.portfolioSnapshots) {
      Iterable<PortfolioSnapshotEntity> rows = snapshots;
      if (where == 'portfolioId = ?' && whereArgs != null) {
        rows = rows.where(
          (PortfolioSnapshotEntity s) => s.portfolioId == whereArgs.first,
        );
      } else if (where == 'portfolioId = ? AND snapshotDate = ?' &&
          whereArgs != null) {
        rows = rows.where(
          (PortfolioSnapshotEntity s) =>
              s.portfolioId == whereArgs[0] && s.snapshotDate == whereArgs[1],
        );
      }
      final bool descending =
          orderBy != null && orderBy.toUpperCase().contains('DESC');
      final List<PortfolioSnapshotEntity> sorted = rows.toList()
        ..sort(
          (PortfolioSnapshotEntity a, PortfolioSnapshotEntity b) => descending
              ? b.snapshotDate.compareTo(a.snapshotDate)
              : a.snapshotDate.compareTo(b.snapshotDate),
        );
      final Iterable<PortfolioSnapshotEntity> bounded = limit == null
          ? sorted
          : sorted.take(limit);
      return bounded.map((PortfolioSnapshotEntity s) => s.toMap()).toList();
    }
    return const <Map<String, Object?>>[];
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    if (table == Tables.portfolios) {
      int id = (values['id'] as int?) ?? _nextPortfolioId++;
      while (portfolios.any((PortfolioEntity p) => p.id == id)) {
        id = _nextPortfolioId++;
      }
      if (id >= _nextPortfolioId) _nextPortfolioId = id + 1;
      portfolios.add(
        PortfolioEntity.fromMap(<String, Object?>{...values, 'id': id}),
      );
      return id;
    }
    if (table == Tables.assets) {
      final int id = (values['id'] as int?) ?? _nextAssetId++;
      assets.add(AssetEntity.fromMap(<String, Object?>{...values, 'id': id}));
      return id;
    }
    if (table == Tables.liabilities) {
      final int id = (values['id'] as int?) ?? _nextLiabilityId++;
      liabilities.add(
        LiabilityEntity.fromMap(<String, Object?>{...values, 'id': id}),
      );
      return id;
    }
    return 0;
  }

  @override
  Future<int> rawInsert(String sql, [List<Object?>? arguments]) async {
    rawInserts.add((sql: sql, args: arguments));
    if (sql.contains(Tables.portfolioSnapshots) && arguments != null) {
      final int portfolioId = arguments[0] as int;
      final String snapshotDate = arguments[1] as String;
      final PortfolioSnapshotEntity incoming = PortfolioSnapshotEntity(
        id: _nextSnapshotId,
        portfolioId: portfolioId,
        snapshotDate: snapshotDate,
        totalAssets: (arguments[2] as num).toDouble(),
        totalLiabilities: (arguments[3] as num).toDouble(),
        netWorth: (arguments[4] as num).toDouble(),
        baseCurrency: arguments[5] as String,
        updatedAt: arguments[6] as int,
      );
      final int existingIdx = snapshots.indexWhere(
        (PortfolioSnapshotEntity s) =>
            s.portfolioId == portfolioId && s.snapshotDate == snapshotDate,
      );
      if (existingIdx >= 0) {
        snapshots[existingIdx] = incoming.copyWith(
          id: snapshots[existingIdx].id,
        );
        return snapshots[existingIdx].id;
      }
      _nextSnapshotId++;
      snapshots.add(incoming);
      return incoming.id;
    }
    return 0;
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    if (table == Tables.portfolios && where == 'id = ?' && whereArgs != null) {
      final int id = whereArgs.first as int;
      portfolios.removeWhere((PortfolioEntity p) => p.id == id);
      assets.removeWhere((AssetEntity a) => a.portfolioId == id);
      liabilities.removeWhere((LiabilityEntity l) => l.portfolioId == id);
      snapshots.removeWhere((PortfolioSnapshotEntity s) => s.portfolioId == id);
      return 1;
    }
    return 0;
  }

  @override
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) async => 1;

  @override
  Future<void> close() async {}

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) => action(_RecordingTxn(this));
}

class _RecordingTxn extends Fake implements Transaction {
  _RecordingTxn(this._db);

  final _RecordingDb _db;

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) =>
      _db.execute(sql, arguments);

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) => _db.query(
    table,
    distinct: distinct,
    columns: columns,
    where: where,
    whereArgs: whereArgs,
    groupBy: groupBy,
    having: having,
    orderBy: orderBy,
    limit: limit,
    offset: offset,
  );

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) => _db.insert(
    table,
    values,
    nullColumnHack: nullColumnHack,
    conflictAlgorithm: conflictAlgorithm,
  );

  @override
  Future<int> rawInsert(String sql, [List<Object?>? arguments]) =>
      _db.rawInsert(sql, arguments);

  @override
  Batch batch() => _RecordingBatch(_db);

  @override
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) =>
      _db.rawUpdate(sql, arguments);
}

class _RecordingBatch extends Fake implements Batch {
  _RecordingBatch(this._db);

  final _RecordingDb _db;
  final List<Future<Object?> Function()> _ops = <Future<Object?> Function()>[];

  @override
  void insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    _ops.add(
      () => _db.insert(
        table,
        values,
        nullColumnHack: nullColumnHack,
        conflictAlgorithm: conflictAlgorithm,
      ),
    );
  }

  @override
  void rawInsert(String sql, [List<Object?>? arguments]) {
    _ops.add(() => _db.rawInsert(sql, arguments));
  }

  @override
  Future<List<Object?>> commit({
    bool? exclusive,
    bool? noResult,
    bool? continueOnError,
  }) async {
    final List<Object?> results = <Object?>[];
    for (final Future<Object?> Function() op in _ops) {
      results.add(await op());
    }
    return noResult == true ? const <Object?>[] : results;
  }
}

class _InMemoryPortfolioDao extends Fake implements PortfolioDao {
  _InMemoryPortfolioDao(this.items);
  final List<PortfolioEntity> items;

  @override
  Future<List<PortfolioEntity>> getAll() async =>
      List<PortfolioEntity>.unmodifiable(items);

  @override
  Future<PortfolioEntity?> getById(int id) async {
    for (final PortfolioEntity p in items) {
      if (p.id == id) return p;
    }
    return null;
  }
}

class _InMemoryAssetDao extends Fake implements AssetDao {
  final List<AssetEntity> items = <AssetEntity>[];
  int _nextId = 1;

  @override
  Future<List<AssetEntity>> getForPortfolio(int portfolioId) async => items
      .where((AssetEntity a) => a.portfolioId == portfolioId)
      .toList(growable: false);

  @override
  Future<AssetEntity?> getById(int id) async {
    for (final AssetEntity a in items) {
      if (a.id == id) return a;
    }
    return null;
  }

  @override
  Future<int> maxPosition(int portfolioId, AssetType type) async => -1;

  @override
  Future<int> insert(AssetEntity asset) async {
    final int id = asset.id == 0 ? _nextId++ : asset.id;
    items.add(asset.copyWith(id: id));
    return id;
  }

  @override
  Future<void> update(AssetEntity asset) async {
    final int idx = items.indexWhere((AssetEntity a) => a.id == asset.id);
    if (idx >= 0) items[idx] = asset;
  }

  @override
  Future<void> deleteById(int id) async {
    items.removeWhere((AssetEntity a) => a.id == id);
  }
}

class _InMemoryLiabilityDao extends Fake implements LiabilityDao {
  final List<LiabilityEntity> items = <LiabilityEntity>[];
  int _nextId = 1;

  @override
  Future<List<LiabilityEntity>> getForPortfolio(int portfolioId) async => items
      .where((LiabilityEntity l) => l.portfolioId == portfolioId)
      .toList(growable: false);

  @override
  Future<LiabilityEntity?> getById(int id) async {
    for (final LiabilityEntity l in items) {
      if (l.id == id) return l;
    }
    return null;
  }

  @override
  Future<int> maxPosition(int portfolioId, LiabilityType type) async => -1;

  @override
  Future<int> insert(LiabilityEntity liability) async {
    final int id = liability.id == 0 ? _nextId++ : liability.id;
    items.add(liability.copyWith(id: id));
    return id;
  }

  @override
  Future<void> update(LiabilityEntity liability) async {
    final int idx = items.indexWhere(
      (LiabilityEntity l) => l.id == liability.id,
    );
    if (idx >= 0) items[idx] = liability;
  }

  @override
  Future<void> deleteById(int id) async {
    items.removeWhere((LiabilityEntity l) => l.id == id);
  }
}

class _InMemorySnapshotDao extends Fake implements PortfolioSnapshotDao {
  final List<PortfolioSnapshotEntity> rows = <PortfolioSnapshotEntity>[];
  int upsertCalls = 0;

  @override
  Future<List<PortfolioSnapshotEntity>> getForPortfolio(int portfolioId) async {
    final List<PortfolioSnapshotEntity> list = rows
        .where((PortfolioSnapshotEntity s) => s.portfolioId == portfolioId)
        .toList();
    list.sort((a, b) => a.snapshotDate.compareTo(b.snapshotDate));
    return list;
  }

  @override
  Future<PortfolioSnapshotEntity?> getForPortfolioOnDate(
    int portfolioId,
    String snapshotDate,
  ) async {
    for (final PortfolioSnapshotEntity s in rows) {
      if (s.portfolioId == portfolioId && s.snapshotDate == snapshotDate) {
        return s;
      }
    }
    return null;
  }

  @override
  Future<PortfolioSnapshotEntity?> getLatestForPortfolio(
    int portfolioId,
  ) async {
    final List<PortfolioSnapshotEntity> list = await getForPortfolio(
      portfolioId,
    );
    return list.isEmpty ? null : list.last;
  }

  @override
  Future<bool> hasInDateRange(
    int portfolioId,
    String startDate,
    String endDate,
  ) async => rows.any(
    (PortfolioSnapshotEntity s) =>
        s.portfolioId == portfolioId &&
        s.snapshotDate.compareTo(startDate) >= 0 &&
        s.snapshotDate.compareTo(endDate) <= 0,
  );

  @override
  Future<bool> hasAnyForPortfolio(int portfolioId) async =>
      rows.any((PortfolioSnapshotEntity s) => s.portfolioId == portfolioId);

  @override
  Future<bool> hasAny() async => rows.isNotEmpty;

  @override
  Stream<bool> observeHasAny() => Stream<bool>.value(rows.isNotEmpty);

  @override
  Future<int> deleteAll() async {
    final int count = rows.length;
    rows.clear();
    return count;
  }

  @override
  Future<void> upsert(PortfolioSnapshotEntity snapshot) async {
    upsertCalls++;
    final int idx = rows.indexWhere(
      (PortfolioSnapshotEntity s) =>
          s.portfolioId == snapshot.portfolioId &&
          s.snapshotDate == snapshot.snapshotDate,
    );
    if (idx >= 0) {
      rows[idx] = snapshot.copyWith(id: rows[idx].id);
    } else {
      rows.add(snapshot.copyWith(id: rows.length + 1));
    }
  }
}

class _ShellPortfolios extends Fake implements PortfolioRepository {
  @override
  Stream<List<PortfolioEntity>> observeAll() =>
      Stream<List<PortfolioEntity>>.value(const <PortfolioEntity>[
        PortfolioEntity(
          id: 1,
          name: 'Personal',
          isDefault: true,
          createdAt: 0,
          updatedAt: 0,
        ),
      ]);

  @override
  Future<int> ensureDefaultPortfolio([
    String defaultName = 'My Portfolio',
  ]) async => 1;
}

class _ShellAssets extends Fake implements AssetRepository {
  @override
  Stream<List<AssetEntity>> observeForPortfolio(int portfolioId) =>
      Stream<List<AssetEntity>>.value(const <AssetEntity>[
        AssetEntity(
          id: 1,
          portfolioId: 1,
          type: AssetType.cash,
          name: 'Reserve',
          currency: 'INR',
          manualValue: 600000,
          createdAt: 0,
          updatedAt: 0,
        ),
      ]);
}

class _ShellLiabilities extends Fake implements LiabilityRepository {
  @override
  Stream<List<LiabilityEntity>> observeForPortfolio(int portfolioId) =>
      Stream<List<LiabilityEntity>>.value(const <LiabilityEntity>[
        LiabilityEntity(
          id: 1,
          portfolioId: 1,
          type: LiabilityType.loan,
          name: 'Car loan',
          currency: 'INR',
          amount: 100000,
          createdAt: 0,
          updatedAt: 0,
        ),
      ]);
}

class _ShellFx extends Fake implements FxRepository {
  @override
  Stream<CurrencyConverter> get converter => Stream<CurrencyConverter>.value(
    const CurrencyConverter(<String, double>{'INR': 80.0}),
  );

  @override
  Future<Result<void>> ensureFreshRates([int maxAgeMillis = 0]) async =>
      Result<void>.success(null);

  @override
  Future<int?> latestTimestamp() async => null;
}

class _ShellBackup extends Fake implements BackupRepository {}

class _ShellContainer extends Fake implements AppContainer {
  _ShellContainer({
    required this.settingsRepository,
    required this.snapshotRepository,
  });

  @override
  final SettingsRepository settingsRepository;
  @override
  final FakeSnapshotRepository snapshotRepository;
  @override
  final PortfolioRepository portfolioRepository = _ShellPortfolios();
  @override
  final AssetRepository assetRepository = _ShellAssets();
  @override
  final LiabilityRepository liabilityRepository = _ShellLiabilities();
  @override
  final FxRepository fxRepository = _ShellFx();
  @override
  final BackupRepository backupRepository = _ShellBackup();
  @override
  final AppLockCoordinator appLock = AppLockCoordinator(
    authenticator: FakeBiometricAuthenticator(),
  );
  @override
  BiometricAuthenticator get biometricAuthenticator =>
      FakeBiometricAuthenticator();
}

List<PortfolioSnapshotEntity> _sampleSnapshots({
  int portfolioId = 1,
  String currency = 'INR',
  bool mixedFx = false,
  bool crossesZero = false,
}) {
  if (crossesZero) {
    return <PortfolioSnapshotEntity>[
      PortfolioSnapshotEntity(
        id: 1,
        portfolioId: portfolioId,
        snapshotDate: '2026-10-01',
        totalAssets: 250000,
        totalLiabilities: 350000,
        netWorth: -100000,
        baseCurrency: currency,
        updatedAt: 1,
      ),
      PortfolioSnapshotEntity(
        id: 2,
        portfolioId: portfolioId,
        snapshotDate: '2026-11-10',
        totalAssets: 420000,
        totalLiabilities: 300000,
        netWorth: 120000,
        baseCurrency: currency,
        updatedAt: 2,
      ),
      PortfolioSnapshotEntity(
        id: 3,
        portfolioId: portfolioId,
        snapshotDate: '2026-12-09',
        totalAssets: 600000,
        totalLiabilities: 100000,
        netWorth: 500000,
        baseCurrency: currency,
        updatedAt: 3,
      ),
    ];
  }
  return <PortfolioSnapshotEntity>[
    PortfolioSnapshotEntity(
      id: 1,
      portfolioId: portfolioId,
      snapshotDate: '2026-09-15',
      totalAssets: mixedFx ? 5000 : 400000,
      totalLiabilities: mixedFx ? 1250 : 100000,
      netWorth: mixedFx ? 3750 : 300000,
      baseCurrency: mixedFx ? 'USD' : currency,
      updatedAt: 1,
    ),
    PortfolioSnapshotEntity(
      id: 2,
      portfolioId: portfolioId,
      snapshotDate: '2026-10-20',
      totalAssets: 500000,
      totalLiabilities: 120000,
      netWorth: 380000,
      baseCurrency: currency,
      updatedAt: 2,
    ),
    PortfolioSnapshotEntity(
      id: 3,
      portfolioId: portfolioId,
      snapshotDate: '2026-11-25',
      totalAssets: 540000,
      totalLiabilities: 110000,
      netWorth: 430000,
      baseCurrency: currency,
      updatedAt: 3,
    ),
    PortfolioSnapshotEntity(
      id: 4,
      portfolioId: portfolioId,
      snapshotDate: '2026-12-09',
      totalAssets: 600000,
      totalLiabilities: 100000,
      netWorth: 500000,
      baseCurrency: currency,
      updatedAt: 4,
    ),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Schema v6 & PortfolioSnapshotEntity', () {
    test('in-place migration from v5 to v6 creates portfolio_snapshots with cascade FK & unique index', () async {
      final _RecordingDb db = _RecordingDb(userVersion: 5);
      await AppDatabase.prepareOpen(db);

      expect(db.userVersion, AppDatabase.schemaVersion);
      expect(AppDatabase.schemaVersion, 6);
      expect(
        db.executed.any(
          (String sql) =>
              sql.contains('CREATE TABLE IF NOT EXISTS portfolio_snapshots') &&
              sql.contains('ON DELETE CASCADE'),
        ),
        isTrue,
      );
      expect(
        db.executed.any(
          (String sql) => sql.contains(
            'CREATE UNIQUE INDEX IF NOT EXISTS index_portfolio_snapshots_portfolioId_date',
          ),
        ),
        isTrue,
      );
    });

    test(
      'local day parsing validates real calendar dates and DST-safe span math',
      () {
        expect(
          PortfolioSnapshotEntity.formatLocalDay(DateTime(2026, 3, 5, 23, 59)),
          '2026-03-05',
        );
        expect(
          PortfolioSnapshotEntity.parseLocalDay('2024-02-29'),
          DateTime(2024, 2, 29),
        );
        expect(PortfolioSnapshotEntity.parseLocalDay('2026-02-29'), isNull);
        expect(PortfolioSnapshotEntity.parseLocalDay('2026-13-01'), isNull);
        expect(PortfolioSnapshotEntity.parseLocalDay('not-a-date'), isNull);

        // Spans across both spring-forward and fall-back DST dates cleanly.
        expect(
          PortfolioSnapshotEntity.calendarDaysBetween(
            DateTime(2026, 3, 1),
            DateTime(2026, 11, 15),
          ),
          259,
        );
        expect(
          PortfolioSnapshotEntity.addCalendarDays(DateTime(2026, 3, 7), 3),
          DateTime(2026, 3, 10),
        );
      },
    );

    test('PortfolioDao.deleteById notifies portfolioSnapshots table for cascade deletes', () async {
      final _RecordingDb raw = _RecordingDb(userVersion: 6);
      final AppDatabase appDb = AppDatabase(raw);
      addTearDown(appDb.close);
      raw.portfolios.add(
        const PortfolioEntity(
          id: 7,
          name: 'Temp',
          isDefault: false,
          createdAt: 0,
          updatedAt: 0,
        ),
      );

      final List<Set<String>> notifications = <Set<String>>[];
      final StreamSubscription<Set<String>> sub = appDb.changes.listen(
        notifications.add,
      );
      addTearDown(sub.cancel);

      await PortfolioDao(appDb).deleteById(7);
      await Future<void>.delayed(Duration.zero);

      expect(notifications, isNotEmpty);
      expect(notifications.last, contains(Tables.portfolioSnapshots));
    });
  });

  group('PortfolioSnapshotRepository automatic recording & daily upsert', () {
    test('skips empty/unpriced portfolios, upserts same-day edits without duplicates, and appends on a new day', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'base_currency': 'USD',
      });
      final SettingsRepository settings = SettingsRepository(
        await SharedPreferences.getInstance(),
      );
      addTearDown(settings.dispose);

      final _InMemoryPortfolioDao portfolioDao = _InMemoryPortfolioDao(
        const <PortfolioEntity>[
          PortfolioEntity(
            id: 1,
            name: 'Main',
            isDefault: true,
            createdAt: 0,
            updatedAt: 0,
          ),
        ],
      );
      final _InMemoryAssetDao assetDao = _InMemoryAssetDao();
      final _InMemoryLiabilityDao liabilityDao = _InMemoryLiabilityDao();
      final _InMemorySnapshotDao snapshotDao = _InMemorySnapshotDao();
      final FxRepository fx = fxRepositoryForTest(
        rates: const <String, double>{'EUR': 0.8},
      );

      DateTime now = DateTime(2026, 12, 9, 9, 0);
      final PortfolioSnapshotRepository snapshots = PortfolioSnapshotRepository(
        snapshotDao: snapshotDao,
        portfolioDao: portfolioDao,
        assetDao: assetDao,
        liabilityDao: liabilityDao,
        fxRepository: fx,
        settingsRepository: settings,
        clock: () => now,
      );

      final AssetRepository assetRepo = AssetRepository(
        assetDao,
        StockPriceService(
          StockApi(
            client: ApiClient(
              inner: MockClient((_) async => http.Response('{}', 200)),
            ),
          ),
        ),
        fx,
        onPortfolioChanged: snapshots.recordForPortfolio,
      );
      final LiabilityRepository liabilityRepo = LiabilityRepository(
        liabilityDao,
        onPortfolioChanged: snapshots.recordForPortfolio,
      );

      // Empty portfolio should not create a synthetic 0 snapshot.
      await snapshots.recordAllPortfolios();
      expect(snapshotDao.rows, isEmpty);

      // Unpriced offline stock alone should also not record a 0 snapshot yet.
      await assetRepo.save(
        const AssetEntity(
          portfolioId: 1,
          type: AssetType.stock,
          name: 'AAPL',
          currency: 'USD',
          quantity: 10,
          symbol: 'AAPL',
          createdAt: 0,
          updatedAt: 0,
        ),
      );
      expect(snapshotDao.rows, isEmpty);

      // Adding a valued cash asset records today's snapshot.
      final int cashId = await assetRepo.save(
        const AssetEntity(
          portfolioId: 1,
          type: AssetType.cash,
          name: 'Checking',
          currency: 'USD',
          manualValue: 10000,
          createdAt: 0,
          updatedAt: 0,
        ),
      );
      expect(snapshotDao.rows, hasLength(1));
      expect(snapshotDao.rows.single.snapshotDate, '2026-12-09');
      expect(snapshotDao.rows.single.totalAssets, 10000);
      expect(snapshotDao.rows.single.netWorth, 10000);
      final int writesAfterFirst = snapshotDao.upsertCalls;

      // Repeated app open on the same day with identical values skips DB write.
      await snapshots.recordAllPortfolios();
      expect(snapshotDao.upsertCalls, writesAfterFirst);

      // Adding a liability on the same day upserts the SAME day bucket cleanly.
      await liabilityRepo.save(
        const LiabilityEntity(
          portfolioId: 1,
          type: LiabilityType.creditCard,
          name: 'Card',
          currency: 'USD',
          amount: 2500,
          createdAt: 0,
          updatedAt: 0,
        ),
      );
      expect(snapshotDao.rows, hasLength(1));
      expect(snapshotDao.rows.single.totalAssets, 10000);
      expect(snapshotDao.rows.single.totalLiabilities, 2500);
      expect(snapshotDao.rows.single.netWorth, 7500);

      // Advancing to the next local day creates a new snapshot row.
      now = DateTime(2026, 12, 10, 8, 30);
      await assetRepo.save(
        AssetEntity(
          id: cashId,
          portfolioId: 1,
          type: AssetType.cash,
          name: 'Checking',
          currency: 'USD',
          manualValue: 12000,
          createdAt: 0,
          updatedAt: 0,
        ),
      );
      expect(snapshotDao.rows, hasLength(2));
      expect(snapshotDao.rows.last.snapshotDate, '2026-12-10');
      expect(snapshotDao.rows.last.netWorth, 9500);
    });

    test('FxRepository.refreshRates invokes onRatesUpdated to capture updated FX totals', () async {
      bool called = false;
      final FxRepository fx = FxRepository(
        FakeFxRateDao(const <String, double>{}),
        FxApi(
          client: ApiClient(
            inner: MockClient(
              (_) async => http.Response(
                jsonEncode(<String, Object?>{
                  'result': 'success',
                  'rates': <String, double>{'USD': 1.0, 'INR': 84.0},
                }),
                200,
              ),
            ),
          ),
        ),
        onRatesUpdated: () async {
          called = true;
        },
      );
      final Result<void> result = await fx.refreshRates();
      expect(result.isSuccess, isTrue);
      expect(called, isTrue);
    });
  });

  group('Encrypted .okanzo backup & restore with snapshots', () {
    test(
      'round-trips snapshot history in encrypted .okanzo export/import',
      () async {
        final _RecordingDb raw = _RecordingDb(userVersion: 6);
        final AppDatabase appDb = AppDatabase(raw);
        addTearDown(appDb.close);

        raw.portfolios.add(
          const PortfolioEntity(
            id: 1,
            name: 'Personal',
            isDefault: true,
            createdAt: 10,
            updatedAt: 10,
          ),
        );
        raw.assets.add(
          const AssetEntity(
            id: 1,
            portfolioId: 1,
            type: AssetType.cash,
            name: 'Cash',
            currency: 'USD',
            manualValue: 5000,
            createdAt: 10,
            updatedAt: 10,
          ),
        );
        raw.snapshots.addAll(<PortfolioSnapshotEntity>[
          const PortfolioSnapshotEntity(
            id: 1,
            portfolioId: 1,
            snapshotDate: '2026-11-01',
            totalAssets: 4200,
            totalLiabilities: 200,
            netWorth: 4000,
            baseCurrency: 'USD',
            updatedAt: 100,
          ),
          const PortfolioSnapshotEntity(
            id: 2,
            portfolioId: 1,
            snapshotDate: '2026-12-09',
            totalAssets: 5000,
            totalLiabilities: 0,
            netWorth: 5000,
            baseCurrency: 'USD',
            updatedAt: 200,
          ),
        ]);

        final BackupRepository repo = BackupRepository(
          PortfolioDao(appDb),
          AssetDao(appDb),
          LiabilityDao(appDb),
          PortfolioSnapshotDao(appDb),
        );

        final Uint8List encrypted = await repo.export(<int>[1], 'secret-pass');
        final ImportResult restored = await repo.import(
          encrypted,
          'secret-pass',
        );

        expect(restored.portfolios, 1);
        expect(restored.assets, 1);
        expect(restored.snapshots, 2);
        // Newly created portfolio gets id 2 with its own re-parented snapshots.
        final List<PortfolioSnapshotEntity> importedSnaps = raw.snapshots
            .where((PortfolioSnapshotEntity s) => s.portfolioId == 2)
            .toList();
        expect(importedSnaps, hasLength(2));
        expect(importedSnaps.first.snapshotDate, '2026-11-01');
        expect(importedSnaps.last.netWorth, 5000);
      },
    );

    test(
      'imports legacy .okanzo backup without snapshots key cleanly',
      () async {
        final _RecordingDb raw = _RecordingDb(userVersion: 6);
        final AppDatabase appDb = AppDatabase(raw);
        addTearDown(appDb.close);

        final BackupRepository repo = BackupRepository(
          PortfolioDao(appDb),
          AssetDao(appDb),
          LiabilityDao(appDb),
          PortfolioSnapshotDao(appDb),
        );

        final Uint8List legacyJson = Uint8List.fromList(
          utf8.encode(
            jsonEncode(<String, Object?>{
              'schema': 1,
              'app': 'Okanzo',
              'exportedAt': 1700000000000,
              'portfolios': <Object?>[
                <String, Object?>{
                  'name': 'Legacy Portfolio',
                  'isDefault': false,
                  'assets': <Object?>[
                    <String, Object?>{
                      'type': 'CASH',
                      'name': 'Wallet',
                      'currency': 'USD',
                      'manualValue': 100.0,
                      'position': 0,
                    },
                  ],
                  'liabilities': const <Object?>[],
                },
              ],
            }),
          ),
        );
        final Uint8List legacyEncrypted = await BackupCrypto.encryptAsync(
          legacyJson,
          'legacy-pass',
        );
        final ImportResult legacyResult = await repo.import(
          legacyEncrypted,
          'legacy-pass',
        );
        expect(legacyResult.portfolios, 1);
        expect(legacyResult.assets, 1);
        expect(legacyResult.snapshots, 0);
      },
    );

    test('backupToSnapshot rejects malformed dates and non-finite amounts', () {
      expect(
        backupToSnapshot(
          const BackupSnapshot(
            snapshotDate: '2026-02-30',
            totalAssets: 100,
            totalLiabilities: 0,
            netWorth: 100,
            baseCurrency: 'USD',
          ),
          1,
          1000,
        ),
        isNull,
      );
      expect(
        backupToSnapshot(
          const BackupSnapshot(
            snapshotDate: '2026-12-09',
            totalAssets: double.nan,
            totalLiabilities: 0,
            netWorth: 100,
            baseCurrency: 'USD',
          ),
          1,
          1000,
        ),
        isNull,
      );
    });
  });

  group('TrendSeries & monotone cubic spline', () {
    test('converts mixed base-currency points with cached FX and filters ranges cleanly', () {
      final TrendSeries series = buildTrendSeries(
        snapshots: _sampleSnapshots(mixedFx: true),
        displayCurrency: 'INR',
        converter: const CurrencyConverter(<String, double>{'INR': 80.0}),
        range: TrendRange.threeMonths,
      );

      expect(series.hasCurve, isTrue);
      expect(series.hasConvertedPoints, isTrue);
      expect(series.hasApproximateConversions, isFalse);
      // 3750 USD * 80 = 300,000 INR.
      expect(series.visiblePoints.first.netWorth, closeTo(300000, 0.01));
      expect(series.visiblePoints.first.sourceCurrency, 'USD');
      expect(series.visiblePoints.first.isConverted, isTrue);
      expect(series.visiblePoints.last.isConverted, isFalse);

      // 1M range includes a leading anchor point before cutoff so the curve stays continuous.
      final TrendSeries oneMonth = buildTrendSeries(
        snapshots: _sampleSnapshots(mixedFx: true),
        displayCurrency: 'INR',
        converter: const CurrencyConverter(<String, double>{'INR': 80.0}),
        range: TrendRange.oneMonth,
      );
      expect(oneMonth.visiblePoints.length, 3);
      expect(oneMonth.visiblePoints.first.snapshotDate, '2026-10-20');
      expect(oneMonth.isShorterThanRange, isFalse);
    });

    test('delta omits percentage when starting below zero and computes monotonicity without overshoot', () {
      final TrendSeries negSeries = buildTrendSeries(
        snapshots: _sampleSnapshots(crossesZero: true),
        displayCurrency: 'INR',
        converter: const CurrencyConverter.empty(),
        range: TrendRange.threeMonths,
      );
      final TrendDelta delta = negSeries.overallDelta!;
      expect(delta.direction, TrendDirection.up);
      expect(delta.amountChange, 600000);
      expect(delta.percentChange, isNull);
      expect(delta.startValue, -100000);

      // Sharp step data: Fritsch-Carlson must never overshoot above max or below min.
      final List<({double x, double y})> stepPts = <({double x, double y})>[
        (x: 0, y: 100),
        (x: 50, y: 100),
        (x: 100, y: 10),
        (x: 150, y: 10),
        (x: 200, y: 80),
      ];
      final List<CubicCurveSegment> segs = computeMonotoneCubicSegments(
        stepPts,
      );
      expect(segs, hasLength(4));
      for (int i = 0; i < segs.length; i++) {
        final double y0 = stepPts[i].y;
        final double y1 = stepPts[i + 1].y;
        final double lo = y0 < y1 ? y0 : y1;
        final double hi = y0 > y1 ? y0 : y1;
        expect(segs[i].c1y, inInclusiveRange(lo - 1e-6, hi + 1e-6));
        expect(segs[i].c2y, inInclusiveRange(lo - 1e-6, hi + 1e-6));
      }
    });
  });

  group('Hybrid Home sparkline & Statistics scrubbable trend UI', () {
    test('FinanceColors expose exact issue #68 sage line colors', () {
      expect(FinanceColors.light.trendLine, const Color(0xFF3D6249));
      expect(FinanceColors.dark.trendLine, const Color(0xFFC1E1BD));
      expect(trendSageLight, const Color(0xFF3D6249));
      expect(trendSageDark, const Color(0xFFC1E1BD));
    });

    testWidgets(
      'Home sparkline strip respects currency toggle, Hide balances, Simple net worth, and opens Statistics on tap',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'base_currency': 'INR',
          'simple_net_worth': true,
          'last_seen_version': AppReleaseNotes.currentVersion,
        });
        final SettingsRepository settings = SettingsRepository(
          await SharedPreferences.getInstance(),
        );
        addTearDown(settings.dispose);
        final FakeSnapshotRepository snapshots = FakeSnapshotRepository(
          <int, List<PortfolioSnapshotEntity>>{1: _sampleSnapshots()},
        );
        addTearDown(snapshots.dispose);

        final _ShellContainer container = _ShellContainer(
          settingsRepository: settings,
          snapshotRepository: snapshots,
        );

        await tester.pumpWidget(
          AppScope(
            container: container,
            child: MaterialApp(
              theme: buildTheme(brightness: Brightness.light),
              darkTheme: buildTheme(
                brightness: Brightness.dark,
                appTheme: AppTheme.midnight,
              ),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: const AppShell(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Airy 1-line sparkline strip appears inside NetWorthCard on Home.
        expect(
          find.byKey(const ValueKey<String>('net-worth-trend-strip')),
          findsOneWidget,
        );
        expect(find.text('3M history'), findsOneWidget);
        expect(find.textContaining('local snapshots'), findsNothing);
        expect(find.textContaining('+66.7%'), findsOneWidget);

        // Toggling INR -> USD pill updates the sparkline strip delta currency too.
        await tester.tap(find.text('USD'));
        await tester.pumpAndSettle();
        expect(find.textContaining(r'$2.5K (+66.7%)'), findsOneWidget);

        // Hide balances masks monetary amount in delta text while keeping % change.
        await settings.setHideBalances(true);
        await tester.pumpAndSettle();
        final Text hiddenDelta = tester.widget<Text>(
          find.byKey(const ValueKey<String>('net-worth-trend-strip-delta')),
        );
        expect(hiddenDelta.data, '+66.7%');
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('net-worth-trend-strip')),
            matching: find.byIcon(Icons.north_east),
          ),
          findsOneWidget,
        );
        await settings.setHideBalances(false);
        await tester.pumpAndSettle();

        // Tapping the sparkline strip opens Statistics with NetWorthTrendCard at the top.
        await tester.tap(
          find.byKey(const ValueKey<String>('net-worth-trend-strip')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('net-worth-trend-card')),
          findsOneWidget,
        );
        expect(find.text('Net worth history'), findsOneWidget);
        expect(find.text('Overview'), findsOneWidget);
      },
    );

    testWidgets(
      'NetWorthTrendCard supports tap/drag scrubbing, keyboard navigation, A&L overlay, Hide balances, Simple net worth, Day-1, and FX provenance',
      (WidgetTester tester) async {
        TrendRange activeRange = TrendRange.threeMonths;
        bool showBreakdown = false;
        bool hideBalances = false;
        bool simpleNetWorth = true;
        List<PortfolioSnapshotEntity> rawSnaps = _sampleSnapshots(
          mixedFx: true,
        );
        int? pinned;

        await tester.pumpWidget(
          StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              final TrendSeries series = buildTrendSeries(
                snapshots: rawSnaps,
                displayCurrency: 'INR',
                converter: const CurrencyConverter(<String, double>{
                  'INR': 80.0,
                }),
                range: activeRange,
              );
              return MaterialApp(
                theme: buildTheme(brightness: Brightness.dark),
                supportedLocales: AppLocalizations.supportedLocales,
                localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
                  AppLocalizations.delegate,
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                home: Scaffold(
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: <Widget>[
                        NetWorthTrendCard(
                          series: series,
                          hideBalances: hideBalances,
                          simpleNetWorth: simpleNetWorth,
                          showBreakdownSeries: showBreakdown,
                          pinnedIndex: pinned,
                          onPinnedIndexChanged: (int? idx) =>
                              setState(() => pinned = idx),
                          onRangeChanged: (TrendRange r) => setState(() {
                            activeRange = r;
                            pinned = null;
                          }),
                          onToggleBreakdownSeries: () =>
                              setState(() => showBreakdown = !showBreakdown),
                          now: DateTime(2026, 12, 9),
                        ),
                        TextButton(
                          key: const ValueKey<String>('toggle-hide'),
                          onPressed: () =>
                              setState(() => hideBalances = !hideBalances),
                          child: const Text('Toggle hide'),
                        ),
                        TextButton(
                          key: const ValueKey<String>('toggle-simple'),
                          onPressed: () =>
                              setState(() => simpleNetWorth = !simpleNetWorth),
                          child: const Text('Toggle simple'),
                        ),
                        TextButton(
                          key: const ValueKey<String>('set-day1'),
                          onPressed: () => setState(() {
                            rawSnaps = <PortfolioSnapshotEntity>[rawSnaps.last];
                            pinned = null;
                          }),
                          child: const Text('Day 1'),
                        ),
                        TextButton(
                          key: const ValueKey<String>('set-empty'),
                          onPressed: () => setState(() {
                            rawSnaps = const <PortfolioSnapshotEntity>[];
                            pinned = null;
                          }),
                          child: const Text('Empty'),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        );
        await tester.pumpAndSettle();

        // Verify initial readout & FX provenance badge.
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('trend-headline-value')),
              )
              .data,
          CurrencyUtil.formatCompact(500000, 'INR'),
        );
        expect(
          find.byKey(const ValueKey<String>('trend-fx-provenance')),
          findsOneWidget,
        );

        // Tap near the left edge of the chart to pin the earliest snapshot (converted from USD).
        final Offset leftEdge =
            tester.getTopLeft(
              find.byKey(const ValueKey<String>('trend-chart-canvas')),
            ) +
            const Offset(12, 80);
        await tester.tapAt(leftEdge);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('trend-inspect-date-pill')),
          findsOneWidget,
        );
        expect(find.textContaining('from USD'), findsOneWidget);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('trend-headline-value')),
              )
              .data,
          CurrencyUtil.formatCompact(300000, 'INR'),
        );

        // Keyboard navigation steps forward & Escape clears pin.
        final Focus focus = tester.widget<Focus>(
          find
              .ancestor(
                of: find.byKey(const ValueKey<String>('trend-chart-canvas')),
                matching: find.byType(Focus),
              )
              .first,
        );
        final Element canvasEl = tester.element(
          find.byKey(const ValueKey<String>('trend-chart-canvas')),
        );
        Focus.of(canvasEl).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('trend-headline-value')),
              )
              .data,
          CurrencyUtil.formatCompact(380000, 'INR'),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('trend-inspect-date-pill')),
          findsNothing,
        );
        expect(focus.onKeyEvent, isNotNull);

        // Toggle A & L overlay.
        await tester.tap(
          find.byKey(const ValueKey<String>('trend-series-toggle')),
        );
        await tester.pumpAndSettle();
        expect(showBreakdown, isTrue);

        // Switch range to 1M and verify range callback.
        await tester.tap(find.byKey(const ValueKey<String>('trend-range-1M')));
        await tester.pumpAndSettle();
        expect(activeRange, TrendRange.oneMonth);

        // Toggle Simple net worth off -> full formatted amount.
        await tester.tap(find.byKey(const ValueKey<String>('toggle-simple')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('trend-headline-value')),
              )
              .data,
          CurrencyUtil.format(500000, 'INR'),
        );

        // Toggle Hide balances -> headline & breakdown masked.
        await tester.tap(find.byKey(const ValueKey<String>('toggle-hide')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('trend-headline-value')),
              )
              .data,
          CurrencyUtil.masked('INR'),
        );
        expect(find.text(CurrencyUtil.maskShort), findsNWidgets(2));

        // Horizontal drag scrubbing updates headline live and snaps back on release.
        final Offset dragStart =
            tester.getTopLeft(
              find.byKey(const ValueKey<String>('trend-chart-canvas')),
            ) +
            const Offset(20, 80);
        final TestGesture drag = await tester.startGesture(dragStart);
        await tester.pump();
        await drag.moveBy(const Offset(36, 0));
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('trend-inspect-date-pill')),
          findsOneWidget,
        );
        await drag.up();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('trend-inspect-date-pill')),
          findsNothing,
        );

        // Day-1 single snapshot clean state.
        await tester.tap(find.byKey(const ValueKey<String>('set-day1')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('trend-empty-state')),
          findsOneWidget,
        );
        expect(find.text('Your history starts today'), findsOneWidget);

        // Empty (0 snapshots) clean state.
        await tester.tap(find.byKey(const ValueKey<String>('set-empty')));
        await tester.pumpAndSettle();
        expect(find.text('No history yet'), findsOneWidget);

        // Crosses-zero series shows "From -..." sub-note instead of misleading negative %.
        final TrendSeries zeroCrossSeries = buildTrendSeries(
          snapshots: _sampleSnapshots(crossesZero: true),
          displayCurrency: 'INR',
          converter: const CurrencyConverter.empty(),
          range: TrendRange.threeMonths,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: buildTheme(brightness: Brightness.light),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: NetWorthTrendCard(
                  series: zeroCrossSeries,
                  hideBalances: false,
                  simpleNetWorth: true,
                  showBreakdownSeries: false,
                  onRangeChanged: (_) {},
                  onToggleBreakdownSeries: () {},
                  now: DateTime(2026, 12, 9),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('trend-delta-subnote')),
          findsOneWidget,
        );
        expect(find.textContaining('From -'), findsOneWidget);
        expect(
          tester
              .widget<Text>(
                find.descendant(
                  of: find.byKey(const ValueKey<String>('trend-delta-pill')),
                  matching: find.byType(Text),
                ),
              )
              .data,
          isNot(contains('%')),
        );
      },
    );

    test('all new trend localization keys are translated across all 20 non-English locales', () {
      const List<String> keys = <String>[
        'Net worth history',
        '{range} history',
        'History saved on device',
        'View',
        'Off',
        'First balance saved on this device',
        'Saved privately on this device',
        'Past {range} · {count} saved',
        'All history · {count} saved',
        'Latest',
        'All',
        'Today',
        'No change',
        'Up',
        'Down',
        'From {amount}',
        'Started below zero',
        'from {currency}',
        'Showing all {days} days recorded so far',
        'Drag or tap curve to inspect',
        'Converted via cached FX',
        'Some historical values are approximate',
        'Saved on device · {date}',
        'Your history starts today',
        'Okanzo saves one daily balance privately on this device. Your chart appears once a second day is saved.',
        'Okanzo saves one weekly balance privately on this device. Your chart appears once a second week is saved.',
        'Okanzo saves one monthly balance privately on this device. Your chart appears once a second month is saved.',
        'No history yet',
        'Add a holding to save your first balance on this device.',
        'Open net worth history in Statistics',
        'Show assets and liabilities lines',
        'Net worth history chart',
        'Balances hidden',
        'Imported {portfolios} portfolio(s), {assets} assets, {liabilities} liabilities, {snapshots} snapshots',
        'History, rates, export & import',
        'Save periodic balances privately on this device',
        'History frequency',
        'How often net worth is saved on this device',
        'Daily',
        'Weekly',
        'Monthly',
        "Couldn't save history frequency: {error}",
        "Couldn't save net worth history: {error}",
        'Clear saved history',
        'Delete saved net worth history from this device',
        'Clear saved history?',
        'This permanently deletes all saved net worth history on this device. Your portfolios and holdings won’t be affected.',
        'Keep history',
        'Clear history',
        'Saved history cleared',
        "Couldn't clear saved history: {error}",
        'See how your portfolio changes over time, stored privately on this device. Drag or tap the curve to inspect past dates.',
        'See how your portfolio changes over time with private on-device daily, weekly or monthly records and an interactive chart.',
      ];
      for (final Locale locale in AppLocalizations.supportedLocales.skip(1)) {
        final AppLocalizations l10n = AppLocalizations(locale);
        for (final String key in keys) {
          final String translated = l10n.text(key);
          expect(translated.trim(), isNotEmpty, reason: '$locale: $key');
          expect(translated, isNot(key), reason: '$locale: $key');
        }
      }
      expect(
        const AppLocalizations(Locale('de')).text('No history yet'),
        'Noch kein Verlauf vorhanden',
      );
    });
  });

  group('Snapshot cadence setting and recording enforcement', () {
    test('SnapshotCadence.isSamePeriod handles daily, weekly, and monthly boundaries', () {
      // Monday Dec 7, 2026 .. Sunday Dec 13, 2026 are the same ISO week;
      // Monday Dec 14, 2026 starts the next week.
      final DateTime mon = DateTime(2026, 12, 7);
      final DateTime thu = DateTime(2026, 12, 10);
      final DateTime sun = DateTime(2026, 12, 13);
      final DateTime nextMon = DateTime(2026, 12, 14);
      final DateTime nextMonth = DateTime(2027, 1, 1);

      expect(SnapshotCadence.daily.isSamePeriod(mon, mon), isTrue);
      expect(SnapshotCadence.daily.isSamePeriod(mon, thu), isFalse);

      expect(SnapshotCadence.weekly.isSamePeriod(mon, thu), isTrue);
      expect(SnapshotCadence.weekly.isSamePeriod(mon, sun), isTrue);
      expect(SnapshotCadence.weekly.isSamePeriod(sun, nextMon), isFalse);

      expect(SnapshotCadence.monthly.isSamePeriod(mon, nextMon), isTrue);
      expect(SnapshotCadence.monthly.isSamePeriod(mon, nextMonth), isFalse);
    });

    test(
      'PortfolioSnapshotRepository respects weekly and monthly cadences',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'base_currency': 'USD',
        });
        final SettingsRepository settings = SettingsRepository(
          await SharedPreferences.getInstance(),
        );
        addTearDown(settings.dispose);

        final _InMemoryPortfolioDao portfolioDao = _InMemoryPortfolioDao(
          const <PortfolioEntity>[
            PortfolioEntity(
              id: 1,
              name: 'Main',
              isDefault: true,
              createdAt: 1,
              updatedAt: 1,
            ),
          ],
        );
        final _InMemoryAssetDao assetDao = _InMemoryAssetDao();
        final _InMemoryLiabilityDao liabilityDao = _InMemoryLiabilityDao();
        final _InMemorySnapshotDao snapshotDao = _InMemorySnapshotDao();
        final FxRepository fxRepo = fxRepositoryForTest();

        DateTime now = DateTime(2026, 12, 7, 9, 0); // Monday
        final PortfolioSnapshotRepository repo = PortfolioSnapshotRepository(
          snapshotDao: snapshotDao,
          portfolioDao: portfolioDao,
          assetDao: assetDao,
          liabilityDao: liabilityDao,
          fxRepository: fxRepo,
          settingsRepository: settings,
          clock: () => now,
        );

        const int portfolioId = 1;
        await assetDao.insert(
          const AssetEntity(
            portfolioId: portfolioId,
            type: AssetType.cash,
            name: 'Cash',
            currency: 'USD',
            manualValue: 10000,
            createdAt: 1,
            updatedAt: 1,
          ),
        );

        // Weekly: records Monday, skips Thursday in same week, records next Monday.
        await settings.setSnapshotCadence(SnapshotCadence.weekly);
        await repo.recordForPortfolio(portfolioId);
        expect(
          snapshotDao.rows.map((PortfolioSnapshotEntity s) => s.snapshotDate),
          <String>['2026-12-07'],
        );

        // Later on Thursday in the same week -> skipped.
        now = DateTime(2026, 12, 10, 14, 0);
        await repo.recordForPortfolio(portfolioId);
        expect(
          snapshotDao.rows.map((PortfolioSnapshotEntity s) => s.snapshotDate),
          <String>['2026-12-07'],
        );

        // Next week (Monday Dec 14) -> recorded.
        now = DateTime(2026, 12, 14, 10, 0);
        await repo.recordForPortfolio(portfolioId);
        expect(
          snapshotDao.rows.map((PortfolioSnapshotEntity s) => s.snapshotDate),
          <String>['2026-12-07', '2026-12-14'],
        );

        // Monthly: skips Dec 28 (same month), records Jan 2 (next month).
        await settings.setSnapshotCadence(SnapshotCadence.monthly);
        now = DateTime(2026, 12, 28, 10, 0);
        await repo.recordForPortfolio(portfolioId);
        expect(
          snapshotDao.rows.map((PortfolioSnapshotEntity s) => s.snapshotDate),
          <String>['2026-12-07', '2026-12-14'],
        );

        now = DateTime(2027, 1, 2, 10, 0);
        await repo.recordForPortfolio(portfolioId);
        expect(
          snapshotDao.rows.map((PortfolioSnapshotEntity s) => s.snapshotDate),
          <String>['2026-12-07', '2026-12-14', '2027-01-02'],
        );

        // Switching back to daily allows recording on Jan 3.
        await settings.setSnapshotCadence(SnapshotCadence.daily);
        now = DateTime(2027, 1, 3, 10, 0);
        await repo.recordForPortfolio(portfolioId);
        expect(
          snapshotDao.rows.map((PortfolioSnapshotEntity s) => s.snapshotDate),
          <String>['2026-12-07', '2026-12-14', '2027-01-02', '2027-01-03'],
        );
      },
    );

    testWidgets(
      'Settings Data section lets user configure snapshot cadence and persists it',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'base_currency': 'USD',
          'last_seen_version': AppReleaseNotes.currentVersion,
        });
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        final SettingsRepository settings = SettingsRepository(prefs);
        addTearDown(settings.dispose);
        final FakeSnapshotRepository snapshots = FakeSnapshotRepository();
        addTearDown(snapshots.dispose);
        final _ShellContainer container = _ShellContainer(
          settingsRepository: settings,
          snapshotRepository: snapshots,
        );

        await tester.pumpWidget(
          AppScope(
            container: container,
            child: MaterialApp(
              theme: buildTheme(brightness: Brightness.light),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: SettingsScreen(onClose: () {}),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(settings.current.netWorthHistoryEnabled, isTrue);
        expect(settings.current.snapshotCadence, SnapshotCadence.daily);
        await tester.tap(find.text('Data'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(
            const ValueKey<String>('settings-net-worth-history-switch'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey<String>('settings-snapshot-cadence-segmented'),
          ),
          findsOneWidget,
        );
        expect(find.text('History frequency'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey<SnapshotCadence>(SnapshotCadence.weekly)),
        );
        await tester.pumpAndSettle();
        expect(settings.current.snapshotCadence, SnapshotCadence.weekly);
        expect(prefs.getString('snapshot_cadence'), 'WEEKLY');

        await tester.tap(
          find.byKey(const ValueKey<SnapshotCadence>(SnapshotCadence.monthly)),
        );
        await tester.pumpAndSettle();
        expect(settings.current.snapshotCadence, SnapshotCadence.monthly);
        expect(prefs.getString('snapshot_cadence'), 'MONTHLY');

        // Switching Net worth history off persists false and hides frequency.
        await tester.tap(
          find.byKey(
            const ValueKey<String>('settings-net-worth-history-switch'),
          ),
        );
        await tester.pumpAndSettle();
        expect(settings.current.netWorthHistoryEnabled, isFalse);
        expect(prefs.getBool('net_worth_history_enabled'), isFalse);
        expect(
          find.byKey(
            const ValueKey<String>('settings-snapshot-cadence-segmented'),
          ),
          findsNothing,
        );

        // Hub Data summary shows "Off" while disabled.
        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();
        expect(find.text('Off'), findsOneWidget);

        // Turning it back on restores the frequency selector.
        await tester.tap(find.text('Data'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(
            const ValueKey<String>('settings-net-worth-history-switch'),
          ),
        );
        await tester.pumpAndSettle();
        expect(settings.current.netWorthHistoryEnabled, isTrue);
        expect(prefs.getBool('net_worth_history_enabled'), isTrue);
        expect(
          find.byKey(
            const ValueKey<String>('settings-snapshot-cadence-segmented'),
          ),
          findsOneWidget,
        );
      },
    );

    test('cadence check ignores future-dated snapshots and skips missing FX conversions', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'base_currency': 'USD',
      });
      final SettingsRepository settings = SettingsRepository(
        await SharedPreferences.getInstance(),
      );
      addTearDown(settings.dispose);

      final _InMemoryPortfolioDao portfolioDao = _InMemoryPortfolioDao(
        const <PortfolioEntity>[
          PortfolioEntity(
            id: 1,
            name: 'Main',
            isDefault: true,
            createdAt: 1,
            updatedAt: 1,
          ),
        ],
      );
      final _InMemoryAssetDao assetDao = _InMemoryAssetDao();
      final _InMemoryLiabilityDao liabilityDao = _InMemoryLiabilityDao();
      final _InMemorySnapshotDao snapshotDao = _InMemorySnapshotDao();

      // Start with empty FX rates so INR -> USD is an approximate 1:1 fallback.
      final FxRepository emptyFx = fxRepositoryForTest(
        rates: const <String, double>{},
      );
      DateTime now = DateTime(2026, 12, 7, 9, 0);
      final PortfolioSnapshotRepository repoWithEmptyFx =
          PortfolioSnapshotRepository(
            snapshotDao: snapshotDao,
            portfolioDao: portfolioDao,
            assetDao: assetDao,
            liabilityDao: liabilityDao,
            fxRepository: emptyFx,
            settingsRepository: settings,
            clock: () => now,
          );

      await assetDao.insert(
        const AssetEntity(
          portfolioId: 1,
          type: AssetType.cash,
          name: 'INR Cash',
          currency: 'INR',
          manualValue: 80000,
          createdAt: 1,
          updatedAt: 1,
        ),
      );

      await settings.setSnapshotCadence(SnapshotCadence.weekly);
      await repoWithEmptyFx.recordForPortfolio(1);
      expect(snapshotDao.rows, isEmpty);

      // Once FX rates are available, snapshot is recorded accurately.
      final FxRepository readyFx = fxRepositoryForTest(
        rates: const <String, double>{'INR': 80.0},
      );
      final PortfolioSnapshotRepository repo = PortfolioSnapshotRepository(
        snapshotDao: snapshotDao,
        portfolioDao: portfolioDao,
        assetDao: assetDao,
        liabilityDao: liabilityDao,
        fxRepository: readyFx,
        settingsRepository: settings,
        clock: () => now,
      );
      await repo.recordForPortfolio(1);
      expect(snapshotDao.rows, hasLength(1));
      expect(snapshotDao.rows.single.netWorth, closeTo(1000.0, 0.01));

      // Seed a future-dated snapshot (e.g. from timezone ahead); Thursday in
      // the same week must still be skipped rather than duplicating.
      await snapshotDao.upsert(
        const PortfolioSnapshotEntity(
          portfolioId: 1,
          snapshotDate: '2026-12-20',
          totalAssets: 1200,
          totalLiabilities: 0,
          netWorth: 1200,
          baseCurrency: 'USD',
          updatedAt: 2,
        ),
      );
      now = DateTime(2026, 12, 10, 12, 0);
      await repo.recordForPortfolio(1);
      expect(
        snapshotDao.rows.map((PortfolioSnapshotEntity s) => s.snapshotDate),
        <String>['2026-12-07', '2026-12-20'],
      );
    });

    test('buildTrendSeries bounds pre-cutoff anchor and BackupSnapshot.fromJson tolerates bad types', () {
      final TrendSeries series = buildTrendSeries(
        snapshots: const <PortfolioSnapshotEntity>[
          PortfolioSnapshotEntity(
            id: 1,
            portfolioId: 1,
            snapshotDate: '2025-01-01',
            totalAssets: 10000,
            totalLiabilities: 0,
            netWorth: 10000,
            baseCurrency: 'USD',
            updatedAt: 1,
          ),
          PortfolioSnapshotEntity(
            id: 2,
            portfolioId: 1,
            snapshotDate: '2026-12-10',
            totalAssets: 50000,
            totalLiabilities: 0,
            netWorth: 50000,
            baseCurrency: 'USD',
            updatedAt: 2,
          ),
        ],
        displayCurrency: 'USD',
        converter: const CurrencyConverter.empty(),
        range: TrendRange.oneMonth,
      );
      // Distant 2025 snapshot must not be pulled into 1M window.
      expect(series.visiblePoints, hasLength(1));
      expect(series.visiblePoints.single.snapshotDate, '2026-12-10');

      // Malformed JSON types must not throw TypeError; mapper skips invalid snapshot.
      final BackupSnapshot bad = BackupSnapshot.fromJson(<String, Object?>{
        'snapshotDate': 20261210,
        'totalAssets': '100',
        'totalLiabilities': true,
        'netWorth': <Object?>[],
        'baseCurrency': 42,
        'updatedAt': 'now',
      });
      expect(backupToSnapshot(bad, 1, 0), isNull);
    });

    testWidgets(
      'TrendSparklineStrip shows visiblePoints count and cadence-aware Day-1 copy',
      (WidgetTester tester) async {
        final List<PortfolioSnapshotEntity> multiYear =
            <PortfolioSnapshotEntity>[
              const PortfolioSnapshotEntity(
                id: 1,
                portfolioId: 1,
                snapshotDate: '2025-01-01',
                totalAssets: 10000,
                totalLiabilities: 0,
                netWorth: 10000,
                baseCurrency: 'USD',
                updatedAt: 1,
              ),
              const PortfolioSnapshotEntity(
                id: 2,
                portfolioId: 1,
                snapshotDate: '2026-11-01',
                totalAssets: 20000,
                totalLiabilities: 0,
                netWorth: 20000,
                baseCurrency: 'USD',
                updatedAt: 2,
              ),
              const PortfolioSnapshotEntity(
                id: 3,
                portfolioId: 1,
                snapshotDate: '2026-12-10',
                totalAssets: 25000,
                totalLiabilities: 0,
                netWorth: 25000,
                baseCurrency: 'USD',
                updatedAt: 3,
              ),
            ];
        final TrendSeries threeMonth = buildTrendSeries(
          snapshots: multiYear,
          displayCurrency: 'USD',
          converter: const CurrencyConverter.empty(),
          range: TrendRange.threeMonths,
        );
        expect(threeMonth.allPoints, hasLength(3));
        expect(threeMonth.visiblePoints, hasLength(2));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildTheme(brightness: Brightness.light),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Scaffold(
              body: Column(
                children: <Widget>[
                  TrendSparklineStrip(
                    series: threeMonth,
                    hideBalances: false,
                    simpleNetWorth: false,
                  ),
                  TrendSparklineStrip(
                    series: buildTrendSeries(
                      snapshots: <PortfolioSnapshotEntity>[multiYear.last],
                      displayCurrency: 'USD',
                      converter: const CurrencyConverter.empty(),
                      range: TrendRange.threeMonths,
                    ),
                    hideBalances: false,
                    simpleNetWorth: false,
                    snapshotCadence: SnapshotCadence.weekly,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('3M history'), findsOneWidget);
        expect(find.textContaining('local snapshots'), findsNothing);
        expect(find.text('History saved on device'), findsOneWidget);
        expect(find.text('View'), findsOneWidget);
        expect(find.textContaining('Tracking'), findsNothing);
      },
    );

    testWidgets(
      'NetWorthTrendCard breakdown chips prioritize value width on 360dp/390dp phones and avoid overflow on huge values',
      (WidgetTester tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        for (final ({
              double width,
              String currency,
              double assets,
              double liabilities,
              double minValueMaxWidth,
              bool expectFullInTestFont,
            })
            scenario
            in const <
              ({
                double width,
                String currency,
                double assets,
                double liabilities,
                double minValueMaxWidth,
                bool expectFullInTestFont,
              })
            >[
              (
                width: 360,
                currency: 'USD',
                assets: 9500,
                liabilities: 4200,
                minValueMaxWidth: 70,
                expectFullInTestFont: true,
              ),
              (
                width: 360,
                currency: 'INR',
                assets: 162900,
                liabilities: 14500,
                minValueMaxWidth: 70,
                expectFullInTestFont: false,
              ),
              (
                width: 412,
                currency: 'USD',
                assets: 14500,
                liabilities: 12000,
                minValueMaxWidth: 90,
                expectFullInTestFont: true,
              ),
              (
                width: 360,
                currency: 'USD',
                assets: 99999999999999,
                liabilities: 88888888888888,
                minValueMaxWidth: 70,
                expectFullInTestFont: false,
              ),
            ]) {
          tester.view.physicalSize = Size(scenario.width, 800);
          final TrendSeries series = buildTrendSeries(
            snapshots: <PortfolioSnapshotEntity>[
              PortfolioSnapshotEntity(
                id: 1,
                portfolioId: 1,
                snapshotDate: '2026-11-01',
                totalAssets: scenario.assets * 0.9,
                totalLiabilities: scenario.liabilities,
                netWorth: scenario.assets * 0.9 - scenario.liabilities,
                baseCurrency: scenario.currency,
                updatedAt: 1,
              ),
              PortfolioSnapshotEntity(
                id: 2,
                portfolioId: 1,
                snapshotDate: '2026-12-09',
                totalAssets: scenario.assets,
                totalLiabilities: scenario.liabilities,
                netWorth: scenario.assets - scenario.liabilities,
                baseCurrency: scenario.currency,
                updatedAt: 2,
              ),
            ],
            displayCurrency: scenario.currency,
            converter: const CurrencyConverter.empty(),
            range: TrendRange.threeMonths,
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: buildTheme(brightness: Brightness.light),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: Scaffold(
                body: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  children: <Widget>[
                    NetWorthTrendCard(
                      series: series,
                      hideBalances: false,
                      simpleNetWorth: false,
                      showBreakdownSeries: false,
                      onRangeChanged: (_) {},
                      onToggleBreakdownSeries: () {},
                      now: DateTime(2026, 12, 9),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final String expectedAssets = CurrencyUtil.format(
            scenario.assets,
            scenario.currency,
          );
          final String expectedLiabilities = CurrencyUtil.format(
            scenario.liabilities,
            scenario.currency,
          );
          final RenderParagraph assetsParagraph = tester.renderObject(
            find.descendant(
              of: find.byKey(const ValueKey<String>('trend-assets-chip')),
              matching: find.text(expectedAssets),
            ),
          );
          final RenderParagraph liabilitiesParagraph = tester.renderObject(
            find.descendant(
              of: find.byKey(const ValueKey<String>('trend-liabilities-chip')),
              matching: find.text(expectedLiabilities),
            ),
          );
          expect(
            assetsParagraph.constraints.maxWidth,
            greaterThanOrEqualTo(scenario.minValueMaxWidth),
          );
          expect(
            liabilitiesParagraph.constraints.maxWidth,
            greaterThanOrEqualTo(scenario.minValueMaxWidth),
          );
          final RenderBox assetsLabelBox = tester.renderObject(
            find.descendant(
              of: find.byKey(const ValueKey<String>('trend-assets-chip')),
              matching: find.text('Assets'),
            ),
          );
          expect(assetsLabelBox.size.width, greaterThan(0));
          if (scenario.expectFullInTestFont) {
            expect(
              assetsParagraph.didExceedMaxLines,
              isFalse,
              reason:
                  'Assets chip truncated $expectedAssets at ${scenario.width}dp',
            );
            expect(
              liabilitiesParagraph.didExceedMaxLines,
              isFalse,
              reason:
                  'Liabilities chip truncated $expectedLiabilities at ${scenario.width}dp',
            );
          }
        }
      },
    );

    test('disabling Net worth history skips snapshot recording, preserves existing rows, and resumes when re-enabled', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'base_currency': 'USD',
      });
      final SettingsRepository settings = SettingsRepository(
        await SharedPreferences.getInstance(),
      );
      addTearDown(settings.dispose);
      expect(settings.current.netWorthHistoryEnabled, isTrue);

      final _InMemoryPortfolioDao portfolioDao = _InMemoryPortfolioDao(
        const <PortfolioEntity>[
          PortfolioEntity(
            id: 1,
            name: 'Main',
            isDefault: true,
            createdAt: 1,
            updatedAt: 1,
          ),
        ],
      );
      final _InMemoryAssetDao assetDao = _InMemoryAssetDao();
      await assetDao.insert(
        const AssetEntity(
          portfolioId: 1,
          name: 'Cash',
          type: AssetType.cash,
          manualValue: 1000,
          currency: 'USD',
          createdAt: 1,
          updatedAt: 1,
        ),
      );
      final _InMemoryLiabilityDao liabilityDao = _InMemoryLiabilityDao();
      final _InMemorySnapshotDao snapshotDao = _InMemorySnapshotDao();
      final FxRepository fx = fxRepositoryForTest(
        rates: const <String, double>{'USD': 1.0},
      );
      DateTime now = DateTime(2026, 12, 8, 9, 0);
      final PortfolioSnapshotRepository repo = PortfolioSnapshotRepository(
        snapshotDao: snapshotDao,
        portfolioDao: portfolioDao,
        assetDao: assetDao,
        liabilityDao: liabilityDao,
        fxRepository: fx,
        settingsRepository: settings,
        clock: () => now,
      );

      // Day 1 recorded while enabled by default.
      await repo.recordForPortfolio(1);
      expect(await snapshotDao.getForPortfolio(1), hasLength(1));

      // Disable history: existing snapshot stays intact, new days are skipped.
      await settings.setNetWorthHistoryEnabled(false);
      now = DateTime(2026, 12, 9, 9, 0);
      await repo.recordForPortfolio(1);
      await repo.recordAllPortfolios();
      expect(await snapshotDao.getForPortfolio(1), hasLength(1));

      // Re-enable history: recording resumes cleanly on the next call.
      await settings.setNetWorthHistoryEnabled(true);
      await repo.recordAllPortfolios();
      final List<PortfolioSnapshotEntity> after = await snapshotDao
          .getForPortfolio(1);
      expect(after, hasLength(2));
      expect(after.last.snapshotDate, '2026-12-09');

      // Clearing saved history removes all rows and updates hasAny().
      expect(await repo.hasAny(), isTrue);
      expect(await repo.deleteAll(), 2);
      expect(await repo.hasAny(), isFalse);
      expect(await snapshotDao.getForPortfolio(1), isEmpty);
    });

    testWidgets(
      'disabling Net worth history hides Home sparkline row and Statistics history card while keeping donuts visible',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'base_currency': 'INR',
          'simple_net_worth': true,
          'last_seen_version': AppReleaseNotes.currentVersion,
        });
        final SettingsRepository settings = SettingsRepository(
          await SharedPreferences.getInstance(),
        );
        addTearDown(settings.dispose);
        final FakeSnapshotRepository snapshots = FakeSnapshotRepository(
          <int, List<PortfolioSnapshotEntity>>{1: _sampleSnapshots()},
        );
        addTearDown(snapshots.dispose);

        final _ShellContainer container = _ShellContainer(
          settingsRepository: settings,
          snapshotRepository: snapshots,
        );

        await tester.pumpWidget(
          AppScope(
            container: container,
            child: MaterialApp(
              theme: buildTheme(brightness: Brightness.light),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: const AppShell(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Visible by default on Home.
        expect(
          find.byKey(const ValueKey<String>('net-worth-trend-strip')),
          findsOneWidget,
        );

        // Switching off hides the strip on Home immediately.
        await settings.setNetWorthHistoryEnabled(false);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('net-worth-trend-strip')),
          findsNothing,
        );

        // Switching to Statistics hides NetWorthTrendCard while keeping donuts.
        await tester.tap(find.text('Statistics'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('net-worth-trend-card')),
          findsNothing,
        );
        expect(find.text('Overview'), findsOneWidget);

        // Switching back on restores NetWorthTrendCard on Statistics and strip on Home.
        await settings.setNetWorthHistoryEnabled(true);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('net-worth-trend-card')),
          findsOneWidget,
        );
        await tester.tap(find.text('Home'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('net-worth-trend-strip')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Settings Data shows Clear saved history when snapshots exist and clears them after confirmation',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'base_currency': 'USD',
        });
        final SettingsRepository settings = SettingsRepository(
          await SharedPreferences.getInstance(),
        );
        addTearDown(settings.dispose);
        final FakeSnapshotRepository snapshots = FakeSnapshotRepository(
          <int, List<PortfolioSnapshotEntity>>{1: _sampleSnapshots()},
        );
        addTearDown(snapshots.dispose);
        final _ShellContainer container = _ShellContainer(
          settingsRepository: settings,
          snapshotRepository: snapshots,
        );

        await tester.pumpWidget(
          AppScope(
            container: container,
            child: MaterialApp(
              theme: buildTheme(brightness: Brightness.light),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: SettingsScreen(onClose: () {}),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Data'));
        await tester.pumpAndSettle();

        // Visible when history is ON and snapshots exist.
        expect(
          find.byKey(const ValueKey<String>('settings-clear-history-row')),
          findsOneWidget,
        );

        // Still visible after turning Net worth history OFF while snapshots remain.
        await tester.tap(
          find.byKey(
            const ValueKey<String>('settings-net-worth-history-switch'),
          ),
        );
        await tester.pumpAndSettle();
        expect(settings.current.netWorthHistoryEnabled, isFalse);
        expect(
          find.byKey(const ValueKey<String>('settings-clear-history-row')),
          findsOneWidget,
        );

        // Cancelling keeps existing snapshots intact.
        await tester.tap(
          find.byKey(const ValueKey<String>('settings-clear-history-row')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Clear saved history?'), findsOneWidget);
        await tester.tap(find.text('Keep history'));
        await tester.pumpAndSettle();
        expect(snapshots.deleteAllCalls, 0);
        expect(await snapshots.hasAny(), isTrue);

        // Confirming clears all saved snapshots and hides the row.
        await tester.tap(
          find.byKey(const ValueKey<String>('settings-clear-history-row')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Clear history'));
        await tester.pumpAndSettle();
        expect(snapshots.deleteAllCalls, 1);
        expect(await snapshots.hasAny(), isFalse);
        expect(
          find.byKey(const ValueKey<String>('settings-clear-history-row')),
          findsNothing,
        );
        expect(find.text('Saved history cleared'), findsOneWidget);
      },
    );
  });
}
