import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqflite_sqlcipher/sqflite.dart';

/// Table names, also used as change-notification topics.
class Tables {
  const Tables._();

  static const String portfolios = 'portfolios';
  static const String assets = 'assets';
  static const String liabilities = 'liabilities';
  static const String fxRates = 'fx_rates';
  static const String portfolioSnapshots = 'portfolio_snapshots';
}

/// The encrypted SQLCipher database holding every portfolio, asset, liability
/// and cached exchange rate. Nothing here ever leaves the device.
///
/// Room invalidates queries automatically; sqflite does not, so writes announce
/// the tables they touched through [changes] and [watch] re-runs the read.
class AppDatabase {
  AppDatabase(this.db);

  static const String databaseName = 'okanzo.db';

  /// The pre-rebrand database filename. Kept only so upgrading users' data can
  /// be migrated to [databaseName] (see AppContainer); it is not a brand name.
  static const String legacyDatabaseName = 'mywealth.db';
  static const int schemaVersion = 8;

  final Database db;

  final StreamController<Set<String>> _changes =
      StreamController<Set<String>>.broadcast();

  /// Opens (or creates) the encrypted database with [password] as the key.
  ///
  /// Migrations are managed manually via `PRAGMA user_version` instead of
  /// sqflite's `version`/`onCreate`/`onUpgrade` callbacks. Those callbacks make
  /// sqflite_common cast the open options to its concrete
  /// `SqfliteOpenDatabaseOptions`, which the `sqflite_sqlcipher` options object
  /// does not extend, so the version-managed open path throws
  /// "SqfliteSqlCipherOpenDatabaseOptions is not a subtype of
  /// SqfliteOpenDatabaseOptions". Opening with just the password sidesteps that
  /// path entirely while keeping the exact same schema and migration steps.
  static Future<AppDatabase> open({
    required String path,
    required String password,
  }) async {
    final Database db = await openDatabase(path, password: password);
    await prepareOpen(db);
    return AppDatabase(db);
  }

  /// Configures SQLite pragmas and applies any pending migrations up to
  /// [schemaVersion], tracking progress with `PRAGMA user_version`.
  @visibleForTesting
  static Future<void> prepareOpen(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
    await db.rawQuery('PRAGMA journal_mode = WAL');
    await db.execute('PRAGMA synchronous = FULL');
    final int currentVersion =
        Sqflite.firstIntValue(await db.rawQuery('PRAGMA user_version')) ?? 0;

    if (currentVersion >= schemaVersion) return;

    if (currentVersion == 0) {
      await db.transaction((Transaction txn) async {
        for (final String statement in _createStatements) {
          await txn.execute(statement);
        }
      });
      await db.execute('PRAGMA user_version = $schemaVersion');
      return;
    }

    if (currentVersion < 2) {
      await db.transaction((Transaction txn) async {
        await txn.execute(
          'ALTER TABLE assets ADD COLUMN position INTEGER NOT NULL DEFAULT 0',
        );
        await txn.execute(
          'ALTER TABLE liabilities '
          'ADD COLUMN position INTEGER NOT NULL DEFAULT 0',
        );
      });
    }

    if (currentVersion < 3) {
      await db.transaction((Transaction txn) async {
        await txn.execute('ALTER TABLE assets ADD COLUMN customName TEXT');
      });
    }

    for (final String statement in _orderingIndexStatements) {
      await db.execute(statement);
    }

    if (currentVersion < 4) {
      await db.transaction((Transaction txn) async {
        await txn.execute('ALTER TABLE assets ADD COLUMN metal TEXT');
        await txn.execute('ALTER TABLE assets ADD COLUMN purity TEXT');
        await txn.execute('PRAGMA user_version = 4');
      });
    }
    if (currentVersion < 5) {
      await db.transaction((Transaction txn) async {
        await txn.execute(
          'ALTER TABLE assets ADD COLUMN customPrice INTEGER NOT NULL DEFAULT 0',
        );
        await txn.execute(
          'ALTER TABLE assets ADD COLUMN useTotalValue INTEGER NOT NULL DEFAULT 0',
        );
        await txn.execute('PRAGMA user_version = 5');
      });
    }
    if (currentVersion < 6) {
      await db.transaction((Transaction txn) async {
        for (final String statement in _snapshotTableStatements) {
          await txn.execute(statement);
        }
        await txn.execute('PRAGMA user_version = 6');
      });
    }
    if (currentVersion < 7) {
      await db.transaction((Transaction txn) async {
        await txn.execute(
          'ALTER TABLE portfolios '
          'ADD COLUMN isLocked INTEGER NOT NULL DEFAULT 0',
        );
        await txn.execute('PRAGMA user_version = 7');
      });
    }
    if (currentVersion < 8) {
      await db.transaction((Transaction txn) async {
        await txn.execute('ALTER TABLE assets ADD COLUMN scheduleJson TEXT');
        await txn.execute(
          'ALTER TABLE liabilities ADD COLUMN scheduleJson TEXT',
        );
        await txn.execute('PRAGMA user_version = 8');
      });
    }
  }

  /// Emits the set of tables touched by the most recent write.
  Stream<Set<String>> get changes => _changes.stream;

  /// Announces that [tables] changed so open [watch] streams reload.
  void notify(Set<String> tables) {
    if (!_changes.isClosed) _changes.add(tables);
  }

  /// Runs [load] now and again whenever any of [tables] changes.
  Stream<T> watch<T>(Set<String> tables, Future<T> Function() load) async* {
    yield await load();
    await for (final Set<String> changed in changes) {
      if (changed.any(tables.contains)) {
        yield await load();
      }
    }
  }

  Future<void> close() async {
    await _changes.close();
    await db.close();
  }

  static const List<String> _createStatements = <String>[
    'CREATE TABLE IF NOT EXISTS portfolios ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, '
        'name TEXT NOT NULL, '
        'isDefault INTEGER NOT NULL, '
        'isLocked INTEGER NOT NULL DEFAULT 0, '
        'createdAt INTEGER NOT NULL, '
        'updatedAt INTEGER NOT NULL)',
    'CREATE TABLE IF NOT EXISTS assets ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, '
        'portfolioId INTEGER NOT NULL, '
        'type TEXT NOT NULL, '
        'name TEXT NOT NULL, '
        'customName TEXT, '
        'currency TEXT NOT NULL, '
        'quantity REAL, '
        'pricePerUnit REAL, '
        'metal TEXT, '
        'purity TEXT, '
        'customPrice INTEGER NOT NULL DEFAULT 0, '
        'useTotalValue INTEGER NOT NULL DEFAULT 0, '
        'symbol TEXT, '
        'lastPrice REAL, '
        'lastPriceTimestamp INTEGER, '
        'manualValue REAL, '
        'scheduleJson TEXT, '
        'notes TEXT, '
        'position INTEGER NOT NULL DEFAULT 0, '
        'createdAt INTEGER NOT NULL, '
        'updatedAt INTEGER NOT NULL, '
        'FOREIGN KEY(portfolioId) REFERENCES portfolios(id) '
        'ON UPDATE NO ACTION ON DELETE CASCADE)',
    'CREATE INDEX IF NOT EXISTS index_assets_portfolioId '
        'ON assets (portfolioId)',
    'CREATE INDEX IF NOT EXISTS index_assets_portfolioId_position_updatedAt '
        'ON assets (portfolioId, position ASC, updatedAt DESC)',
    'CREATE TABLE IF NOT EXISTS liabilities ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, '
        'portfolioId INTEGER NOT NULL, '
        'type TEXT NOT NULL, '
        'name TEXT NOT NULL, '
        'currency TEXT NOT NULL, '
        'amount REAL NOT NULL, '
        'scheduleJson TEXT, '
        'notes TEXT, '
        'position INTEGER NOT NULL DEFAULT 0, '
        'createdAt INTEGER NOT NULL, '
        'updatedAt INTEGER NOT NULL, '
        'FOREIGN KEY(portfolioId) REFERENCES portfolios(id) '
        'ON UPDATE NO ACTION ON DELETE CASCADE)',
    'CREATE INDEX IF NOT EXISTS index_liabilities_portfolioId '
        'ON liabilities (portfolioId)',
    'CREATE INDEX IF NOT EXISTS '
        'index_liabilities_portfolioId_position_updatedAt '
        'ON liabilities (portfolioId, position ASC, updatedAt DESC)',
    'CREATE TABLE IF NOT EXISTS fx_rates ('
        'currency TEXT NOT NULL, '
        'unitsPerUsd REAL NOT NULL, '
        'timestamp INTEGER NOT NULL, '
        'PRIMARY KEY(currency))',
    ..._snapshotTableStatements,
  ];

  static const List<String> _snapshotTableStatements = <String>[
    'CREATE TABLE IF NOT EXISTS portfolio_snapshots ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, '
        'portfolioId INTEGER NOT NULL, '
        'snapshotDate TEXT NOT NULL, '
        'totalAssets REAL NOT NULL, '
        'totalLiabilities REAL NOT NULL, '
        'netWorth REAL NOT NULL, '
        'baseCurrency TEXT NOT NULL, '
        'updatedAt INTEGER NOT NULL, '
        'FOREIGN KEY(portfolioId) REFERENCES portfolios(id) '
        'ON UPDATE NO ACTION ON DELETE CASCADE)',
    'CREATE UNIQUE INDEX IF NOT EXISTS '
        'index_portfolio_snapshots_portfolioId_date '
        'ON portfolio_snapshots (portfolioId, snapshotDate ASC)',
  ];

  static const List<String> _orderingIndexStatements = <String>[
    'CREATE INDEX IF NOT EXISTS index_assets_portfolioId_position_updatedAt '
        'ON assets (portfolioId, position ASC, updatedAt DESC)',
    'CREATE INDEX IF NOT EXISTS '
        'index_liabilities_portfolioId_position_updatedAt '
        'ON liabilities (portfolioId, position ASC, updatedAt DESC)',
  ];
}
