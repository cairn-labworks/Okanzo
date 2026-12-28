import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/l10n/app_localizations.dart';
import 'package:okanzo/ui/portfolio/portfolio_list_view_model.dart';
import 'package:okanzo/ui/portfolio/portfolio_screen.dart';
import 'package:okanzo/ui/theme/theme.dart';
import 'package:okanzo/util/result.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'helpers/fake_snapshot_repository.dart';

class _InMemoryDb extends Fake implements Database {
  _InMemoryDb({this.userVersion = AppDatabase.schemaVersion});

  int userVersion;
  final List<String> executed = <String>[];
  final List<PortfolioEntity> portfolios = <PortfolioEntity>[];
  final List<AssetEntity> assets = <AssetEntity>[];
  final List<LiabilityEntity> liabilities = <LiabilityEntity>[];
  int _nextPortfolioId = 1;
  int _nextAssetId = 1;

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
    final String upper = sql.toUpperCase();
    if (upper.contains('PRAGMA USER_VERSION')) {
      return <Map<String, Object?>>[
        <String, Object?>{'user_version': userVersion},
      ];
    }
    if (upper.contains('PRAGMA JOURNAL_MODE')) {
      return const <Map<String, Object?>>[
        <String, Object?>{'journal_mode': 'wal'},
      ];
    }
    if (upper.contains('SELECT COUNT(*) FROM PORTFOLIOS')) {
      return <Map<String, Object?>>[
        <String, Object?>{'COUNT(*)': portfolios.length},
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
      } else if (where == 'isDefault = 1') {
        rows = rows.where((PortfolioEntity p) => p.isDefault);
      }
      final List<PortfolioEntity> sorted = rows.toList()
        ..sort((PortfolioEntity a, PortfolioEntity b) {
          if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
      final Iterable<PortfolioEntity> limited = limit == null
          ? sorted
          : sorted.take(limit);
      return limited.map((PortfolioEntity p) => p.toMap()).toList();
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
      final int id = _nextPortfolioId++;
      portfolios.add(
        PortfolioEntity.fromMap(<String, Object?>{...values, 'id': id}),
      );
      return id;
    }
    if (table == Tables.assets) {
      final int id = _nextAssetId++;
      assets.add(AssetEntity.fromMap(<String, Object?>{...values, 'id': id}));
      return id;
    }
    return 0;
  }

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    if (table == Tables.portfolios && where == 'id = ?' && whereArgs != null) {
      final int id = whereArgs.first as int;
      int updated = 0;
      for (int i = 0; i < portfolios.length; i++) {
        if (portfolios[i].id == id) {
          portfolios[i] = portfolios[i].copyWith(
            name: values['name'] as String?,
            isDefault: values.containsKey('isDefault')
                ? (values['isDefault'] as int) != 0
                : null,
            isLocked: values.containsKey('isLocked')
                ? (values['isLocked'] as int) != 0
                : null,
            updatedAt: values['updatedAt'] as int?,
          );
          updated++;
        }
      }
      return updated;
    }
    return 0;
  }

  @override
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) async {
    if (sql.contains('SET isDefault = 0')) {
      for (int i = 0; i < portfolios.length; i++) {
        portfolios[i] = portfolios[i].copyWith(isDefault: false);
      }
      return portfolios.length;
    }
    if (sql.contains('SET isDefault = 1 WHERE id = ?') && arguments != null) {
      final int id = arguments.first as int;
      for (int i = 0; i < portfolios.length; i++) {
        if (portfolios[i].id == id) {
          portfolios[i] = portfolios[i].copyWith(isDefault: true);
          return 1;
        }
      }
    }
    return 0;
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    if (table == Tables.portfolios && whereArgs != null) {
      final int id = whereArgs.first as int;
      final bool requireUnlocked = where?.contains('isLocked = 0') ?? false;
      final int before = portfolios.length;
      portfolios.removeWhere(
        (PortfolioEntity p) => p.id == id && (!requireUnlocked || !p.isLocked),
      );
      return before - portfolios.length;
    }
    return 0;
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) => action(_InMemoryTransaction(this));
}

class _InMemoryTransaction extends Fake implements Transaction {
  _InMemoryTransaction(this._db);

  final _InMemoryDb _db;

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) =>
      _db.execute(sql, arguments);

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) => _db.rawQuery(sql, arguments);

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
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) => _db.update(
    table,
    values,
    where: where,
    whereArgs: whereArgs,
    conflictAlgorithm: conflictAlgorithm,
  );

  @override
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) =>
      _db.rawUpdate(sql, arguments);

  @override
  Future<int> delete(String table, {String? where, List<Object?>? whereArgs}) =>
      _db.delete(table, where: where, whereArgs: whereArgs);

  @override
  Batch batch() => _InMemoryBatch(_db);
}

class _InMemoryBatch extends Fake implements Batch {
  _InMemoryBatch(this._db);

  final _InMemoryDb _db;
  final List<Future<void> Function()> _ops = <Future<void> Function()>[];

  @override
  void insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    _ops.add(() => _db.insert(table, values));
  }

  @override
  Future<List<Object?>> commit({
    bool? exclusive,
    bool? noResult,
    bool? continueOnError,
  }) async {
    for (final Future<void> Function() op in _ops) {
      await op();
    }
    return const <Object?>[];
  }
}

class _NoopStockPriceService extends Fake implements StockPriceService {}

class _NoopFxRepository extends Fake implements FxRepository {
  @override
  Stream<CurrencyConverter> get converter =>
      Stream<CurrencyConverter>.value(const CurrencyConverter.empty());

  @override
  Future<Result<void>> ensureFreshRates([int maxAgeMillis = 0]) async =>
      Result<void>.success(null);

  @override
  Future<int?> latestTimestamp() async => null;
}

class _TestContainer extends Fake implements AppContainer {
  _TestContainer({
    required this.settingsRepository,
    required this.portfolioRepository,
    required this.assetRepository,
    required this.liabilityRepository,
    required this.backupRepository,
  });

  @override
  final SettingsRepository settingsRepository;

  @override
  DateTime Function() get clock => DateTime.now;

  @override
  final PortfolioRepository portfolioRepository;

  @override
  final AssetRepository assetRepository;

  @override
  final LiabilityRepository liabilityRepository;

  @override
  final FxRepository fxRepository = _NoopFxRepository();

  @override
  final PortfolioSnapshotRepository snapshotRepository =
      FakeSnapshotRepository();

  @override
  final BackupRepository backupRepository;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Schema v7 migration & PortfolioRepository lock rules', () {
    test(
      'in-place migration from v6 to current adds isLocked column',
      () async {
        final _InMemoryDb db = _InMemoryDb(userVersion: 6);
        await AppDatabase.prepareOpen(db);

        expect(AppDatabase.schemaVersion, greaterThanOrEqualTo(7));
        expect(db.userVersion, AppDatabase.schemaVersion);
        expect(
          db.executed.any(
            (String sql) => sql.contains(
              'ALTER TABLE portfolios ADD COLUMN isLocked INTEGER NOT NULL DEFAULT 0',
            ),
          ),
          isTrue,
        );
      },
    );

    test('fresh schema includes isLocked on portfolios table', () async {
      final _InMemoryDb db = _InMemoryDb(userVersion: 0);
      await AppDatabase.prepareOpen(db);

      expect(db.userVersion, AppDatabase.schemaVersion);
      expect(
        db.executed.any(
          (String sql) =>
              sql.contains('CREATE TABLE IF NOT EXISTS portfolios') &&
              sql.contains('isLocked INTEGER NOT NULL DEFAULT 0'),
        ),
        isTrue,
      );
    });

    test('locking prevents deletion but allows renaming, default changes, and holding edits', () async {
      final _InMemoryDb raw = _InMemoryDb();
      final AppDatabase appDb = AppDatabase(raw);
      final PortfolioDao portfolioDao = PortfolioDao(appDb);
      final PortfolioRepository portfolios = PortfolioRepository(portfolioDao);
      final AssetRepository assets = AssetRepository(
        AssetDao(appDb),
        _NoopStockPriceService(),
        _NoopFxRepository(),
      );

      final int firstId = await portfolios.create('Primary');
      final int secondId = await portfolios.create('Retirement');

      await portfolios.setLocked(secondId, true);
      expect((await portfolios.getById(secondId))?.isLocked, isTrue);

      // Deletion is refused at both repository and DAO layers while locked.
      expect(await portfolios.delete(secondId), PortfolioDeleteResult.locked);
      expect(await portfolioDao.deleteById(secondId), 0);
      expect(await portfolios.getById(secondId), isNotNull);
      expect(await portfolios.delete(99999), PortfolioDeleteResult.notFound);

      // Changes inside the locked portfolio remain allowed.
      await portfolios.rename(secondId, 'Long Term');
      await portfolios.setDefault(secondId);
      await assets.save(
        AssetEntity(
          portfolioId: secondId,
          type: AssetType.cash,
          name: 'Reserve',
          currency: 'USD',
          manualValue: 2500,
          createdAt: 1,
          updatedAt: 1,
        ),
      );

      final PortfolioEntity? updated = await portfolios.getById(secondId);
      expect(updated?.name, 'Long Term');
      expect(updated?.isDefault, isTrue);
      expect(updated?.isLocked, isTrue);
      expect((await assets.getForPortfolio(secondId)).length, 1);

      // Unlocking allows deletion again (and promotes remaining portfolio).
      await portfolios.setLocked(secondId, false);
      expect((await portfolios.getById(secondId))?.isLocked, isFalse);
      expect(await portfolios.delete(secondId), PortfolioDeleteResult.deleted);
      expect(await portfolios.getById(secondId), isNull);
      expect((await portfolios.getDefault())?.id, firstId);

      // Final unlocked portfolio cannot be deleted.
      expect(
        await portfolios.delete(firstId),
        PortfolioDeleteResult.lastPortfolio,
      );
      expect(await portfolios.getById(firstId), isNotNull);
    });
  });

  group('Backup serialization for locked portfolios', () {
    test('omits isLocked when unlocked, imports legacy backups as unlocked, and preserves existing locked portfolios on name collision', () async {
      const BackupPortfolio unlocked = BackupPortfolio(
        name: 'Main',
        isDefault: true,
        assets: <BackupAsset>[],
        liabilities: <BackupLiability>[],
      );
      expect(unlocked.toJson().containsKey('isLocked'), isFalse);

      // Legacy backup JSON lacking isLocked parses as unlocked.
      final BackupPortfolio parsedLegacy = BackupPortfolio.fromJson(
        <String, Object?>{
          'name': 'Legacy',
          'isDefault': false,
          'assets': <Object?>[],
          'liabilities': <Object?>[],
        },
      );
      expect(parsedLegacy.isLocked, isFalse);

      const BackupPortfolio locked = BackupPortfolio(
        name: 'Vault',
        isDefault: false,
        isLocked: true,
        assets: <BackupAsset>[],
        liabilities: <BackupLiability>[],
      );
      final Map<String, Object?> json = locked.toJson();
      expect(json['isLocked'], isTrue);
      expect(
        BackupPortfolio.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, Object?>,
        ).isLocked,
        isTrue,
      );

      final _InMemoryDb raw = _InMemoryDb();
      final AppDatabase appDb = AppDatabase(raw);
      final PortfolioDao portfolioDao = PortfolioDao(appDb);
      final AssetDao assetDao = AssetDao(appDb);
      final LiabilityDao liabilityDao = LiabilityDao(appDb);
      final PortfolioSnapshotDao snapshotDao = PortfolioSnapshotDao(appDb);
      final PortfolioRepository portfolios = PortfolioRepository(portfolioDao);
      final BackupRepository backup = BackupRepository(
        portfolioDao,
        assetDao,
        liabilityDao,
        snapshotDao,
      );

      final int originalId = await portfolios.create('Protected');
      await portfolios.setLocked(originalId, true);
      final Uint8List encrypted = await backup.export(<int>[
        originalId,
      ], 'secret123');
      await backup.import(encrypted, 'secret123');

      final List<PortfolioEntity> afterLockedImport = await portfolios.getAll();
      expect(afterLockedImport.length, 2);
      final PortfolioEntity original = afterLockedImport.singleWhere(
        (PortfolioEntity p) => p.id == originalId,
      );
      final PortfolioEntity copy = afterLockedImport.singleWhere(
        (PortfolioEntity p) => p.id != originalId,
      );
      expect(original.name, 'Protected');
      expect(original.isLocked, isTrue);
      expect(copy.name, 'Protected (2)');
      expect(copy.isLocked, isTrue);

      // Importing a legacy payload (no isLocked key) colliding with 'Protected'
      // leaves the existing locked portfolio untouched and imports as unlocked.
      final Uint8List legacyPayload = Uint8List.fromList(
        utf8.encode(
          jsonEncode(<String, Object?>{
            'schema': 1,
            'app': 'Okanzo',
            'exportedAt': 1700000000000,
            'portfolios': <Object?>[
              <String, Object?>{
                'name': 'Protected',
                'isDefault': false,
                'assets': <Object?>[],
                'liabilities': <Object?>[],
              },
            ],
          }),
        ),
      );
      final Uint8List encryptedLegacy = await BackupCrypto.encryptAsync(
        legacyPayload,
        'secret123',
      );
      await backup.import(encryptedLegacy, 'secret123');

      final List<PortfolioEntity> afterLegacyImport = await portfolios.getAll();
      expect(afterLegacyImport.length, 3);
      final PortfolioEntity originalAfterLegacy = afterLegacyImport.singleWhere(
        (PortfolioEntity p) => p.id == originalId,
      );
      final PortfolioEntity legacyCopy = afterLegacyImport.singleWhere(
        (PortfolioEntity p) => p.name == 'Protected (3)',
      );
      expect(originalAfterLegacy.name, 'Protected');
      expect(originalAfterLegacy.isLocked, isTrue);
      expect(legacyCopy.isLocked, isFalse);
    });
  });

  group('PortfolioScreen lock UI', () {
    testWidgets(
      'one-click lock shows lock icon, disables delete, preserves edits, and unlock re-enables delete',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        final SettingsRepository settings = SettingsRepository(prefs);
        final _InMemoryDb raw = _InMemoryDb();
        final AppDatabase appDb = AppDatabase(raw);
        final PortfolioDao portfolioDao = PortfolioDao(appDb);
        final AssetDao assetDao = AssetDao(appDb);
        final LiabilityDao liabilityDao = LiabilityDao(appDb);
        final PortfolioRepository portfolios = PortfolioRepository(
          portfolioDao,
        );
        final AssetRepository assets = AssetRepository(
          assetDao,
          _NoopStockPriceService(),
          _NoopFxRepository(),
        );
        final LiabilityRepository liabilities = LiabilityRepository(
          liabilityDao,
        );
        final BackupRepository backup = BackupRepository(
          portfolioDao,
          assetDao,
          liabilityDao,
        );

        await portfolios.create('Primary');
        final int secondaryId = await portfolios.create('Retirement');

        final _TestContainer container = _TestContainer(
          settingsRepository: settings,
          portfolioRepository: portfolios,
          assetRepository: assets,
          liabilityRepository: liabilities,
          backupRepository: backup,
        );

        await tester.pumpWidget(
          AppScope(
            container: container,
            child: MaterialApp(
              theme: buildTheme(brightness: Brightness.light),
              home: const PortfolioScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        Finder cardFor(String name) =>
            find.ancestor(of: find.text(name), matching: find.byType(Card));

        // Initially unlocked: no lock icon on Retirement card.
        expect(
          find.descendant(
            of: cardFor('Retirement'),
            matching: find.byIcon(Icons.lock_outline),
          ),
          findsNothing,
        );

        // Open options on Retirement and click Lock (no PIN/dialog required).
        await tester.tap(
          find.descendant(
            of: cardFor('Retirement'),
            matching: find.byTooltip('More'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Lock'), findsOneWidget);
        await tester.tap(find.text('Lock'));
        await tester.pumpAndSettle();

        // No PIN/password or confirmation dialog appears; lock icon is shown.
        expect(find.byType(AlertDialog), findsNothing);
        expect((await portfolios.getById(secondaryId))?.isLocked, isTrue);
        expect(
          find.descendant(
            of: cardFor('Retirement'),
            matching: find.byIcon(Icons.lock_outline),
          ),
          findsOneWidget,
        );
        // Tooltip excludes semantics so TalkBack/VoiceOver only reads Icon.semanticLabel once.
        final Tooltip lockTooltip = tester.widget(
          find.ancestor(
            of: find.descendant(
              of: cardFor('Retirement'),
              matching: find.byIcon(Icons.lock_outline),
            ),
            matching: find.byType(Tooltip),
          ),
        );
        expect(lockTooltip.excludeFromSemantics, isTrue);
        final Icon lockIcon = tester.widget(
          find.descendant(
            of: cardFor('Retirement'),
            matching: find.byIcon(Icons.lock_outline),
          ),
        );
        expect(lockIcon.semanticLabel, 'Locked');
        expect(
          find.descendant(
            of: cardFor('Primary'),
            matching: find.byIcon(Icons.lock_outline),
          ),
          findsNothing,
        );

        // Open options again: shows Unlock and disables Delete.
        await tester.tap(
          find.descendant(
            of: cardFor('Retirement'),
            matching: find.byTooltip('More'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Unlock'), findsOneWidget);
        final PopupMenuItem<String> deleteItem = tester.widget(
          find.ancestor(
            of: find.text('Delete'),
            matching: find.byType(PopupMenuItem<String>),
          ),
        );
        expect(deleteItem.enabled, isFalse);

        // Rename still works while locked.
        await tester.tap(find.text('Rename'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Retirement Vault');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        expect(find.text('Retirement Vault'), findsOneWidget);
        expect(
          find.descendant(
            of: cardFor('Retirement Vault'),
            matching: find.byIcon(Icons.lock_outline),
          ),
          findsOneWidget,
        );

        // Unlock with one click removes the lock icon and re-enables Delete.
        await tester.tap(
          find.descendant(
            of: cardFor('Retirement Vault'),
            matching: find.byTooltip('More'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Unlock'));
        await tester.pumpAndSettle();

        expect((await portfolios.getById(secondaryId))?.isLocked, isFalse);
        expect(
          find.descendant(
            of: cardFor('Retirement Vault'),
            matching: find.byIcon(Icons.lock_outline),
          ),
          findsNothing,
        );

        await tester.tap(
          find.descendant(
            of: cardFor('Retirement Vault'),
            matching: find.byTooltip('More'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Lock'), findsOneWidget);
        final PopupMenuItem<String> enabledDeleteItem = tester.widget(
          find.ancestor(
            of: find.text('Delete'),
            matching: find.byType(PopupMenuItem<String>),
          ),
        );
        expect(enabledDeleteItem.enabled, isTrue);

        // Deleting now works cleanly.
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Delete'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Retirement Vault'), findsNothing);
      },
    );

    test('PortfolioListViewModel maps typed delete outcomes without relying on cached list state', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final SettingsRepository settings = SettingsRepository(prefs);
      final _InMemoryDb raw = _InMemoryDb();
      final AppDatabase appDb = AppDatabase(raw);
      final PortfolioRepository portfolios = PortfolioRepository(
        PortfolioDao(appDb),
      );
      final AssetRepository assets = AssetRepository(
        AssetDao(appDb),
        _NoopStockPriceService(),
        _NoopFxRepository(),
      );
      final LiabilityRepository liabilities = LiabilityRepository(
        LiabilityDao(appDb),
      );

      final int primaryId = await portfolios.create('Primary');
      final int lockedId = await portfolios.create('Protected');
      await portfolios.setLocked(lockedId, true);

      final PortfolioListViewModel vm = PortfolioListViewModel(
        portfolioRepository: portfolios,
        assetRepository: assets,
        liabilityRepository: liabilities,
        fxRepository: _NoopFxRepository(),
        settingsRepository: settings,
      );
      addTearDown(vm.dispose);

      // Immediately deleting before stream emission still reports the lock message.
      await vm.delete(lockedId);
      expect(vm.message, 'Unlock this portfolio before deleting it');
      expect(await portfolios.getById(lockedId), isNotNull);
      vm.consumeMessage();

      // Deleting a non-existent portfolio produces no misleading snackbar.
      await vm.delete(99999);
      expect(vm.message, isNull);

      // Unlocking and deleting succeeds; deleting the final remaining one reports last-portfolio message.
      await portfolios.setLocked(lockedId, false);
      await vm.delete(lockedId);
      expect(vm.message, isNull);
      expect(await portfolios.getById(lockedId), isNull);

      await vm.delete(primaryId);
      expect(vm.message, 'You must keep at least one portfolio');
      expect(await portfolios.getById(primaryId), isNotNull);
    });
  });

  group('Portfolio lock localizations', () {
    test('Lock, Unlock, Locked, and guard message are localized', () {
      const List<String> keys = <String>[
        'Lock',
        'Unlock',
        'Locked',
        'Unlock this portfolio before deleting it',
      ];
      for (final Locale locale in AppLocalizations.supportedLocales.skip(1)) {
        final AppLocalizations strings = AppLocalizations(locale);
        for (final String key in keys) {
          final String translated = strings.text(key);
          expect(translated.trim(), isNotEmpty, reason: '$locale: $key');
          expect(translated, isNot(key), reason: '$locale: $key');
        }
      }
    });
  });
}
