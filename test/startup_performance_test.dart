import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:okanzo/data/backup/backup_repository.dart';
import 'package:okanzo/data/local/app_database.dart';
import 'package:okanzo/data/local/dao/asset_dao.dart';
import 'package:okanzo/data/local/dao/liability_dao.dart';
import 'package:okanzo/data/local/entity/asset_entity.dart';
import 'package:okanzo/data/local/entity/liability_entity.dart';
import 'package:okanzo/data/local/entity/portfolio_entity.dart';
import 'package:okanzo/data/local/entity/portfolio_snapshot_entity.dart';
import 'package:okanzo/data/repository/asset_repository.dart';
import 'package:okanzo/data/repository/currency_converter.dart';
import 'package:okanzo/data/repository/fx_repository.dart';
import 'package:okanzo/data/repository/liability_repository.dart';
import 'package:okanzo/data/repository/portfolio_repository.dart';
import 'package:okanzo/data/repository/portfolio_snapshot_repository.dart';
import 'package:okanzo/data/repository/settings_repository.dart';
import 'package:okanzo/di/app_container.dart';
import 'package:okanzo/domain/model/app_theme.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/domain/model/liability_type.dart';
import 'package:okanzo/domain/model/net_worth_trend.dart';
import 'package:okanzo/domain/model/release_notes.dart';
import 'package:okanzo/domain/model/theme_mode.dart';
import 'package:okanzo/main.dart';
import 'package:okanzo/ui/components/form_components.dart';
import 'package:okanzo/ui/components/net_worth_trend_card.dart';
import 'package:okanzo/ui/home/home_view_model.dart';
import 'package:okanzo/ui/lock/lock_screen.dart';
import 'package:okanzo/ui/navigation/app_shell.dart';
import 'package:okanzo/ui/statistics/statistics_view_model.dart';
import 'package:okanzo/ui/theme/theme.dart';
import 'package:okanzo/util/app_lock_coordinator.dart';
import 'package:okanzo/util/biometric_authenticator.dart';
import 'package:okanzo/util/currency_util.dart';
import 'package:okanzo/util/result.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'helpers/fake_biometric_authenticator.dart';
import 'helpers/fake_snapshot_repository.dart';

class _RecordingDatabase extends Fake implements Database {
  _RecordingDatabase({required this.userVersion});

  int userVersion;
  final List<String> executed = <String>[];
  final List<String> queried = <String>[];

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
    queried.add(sql);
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
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) => action(_RecordingTransaction(this));
}

class _RecordingTransaction extends Fake implements Transaction {
  _RecordingTransaction(this._db);

  final _RecordingDatabase _db;

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) =>
      _db.execute(sql, arguments);
}

class _CountingPortfolioRepository extends Fake implements PortfolioRepository {
  _CountingPortfolioRepository(this._initial);

  final List<PortfolioEntity> _initial;
  final StreamController<List<PortfolioEntity>> _controller =
      StreamController<List<PortfolioEntity>>.broadcast();
  int ensureDefaultCalls = 0;

  @override
  Stream<List<PortfolioEntity>> observeAll() async* {
    yield _initial;
    yield* _controller.stream;
  }

  @override
  Future<int> ensureDefaultPortfolio([
    String defaultName = 'My Portfolio',
  ]) async {
    ensureDefaultCalls++;
    if (_initial.isEmpty) {
      final PortfolioEntity created = PortfolioEntity(
        id: 1,
        name: defaultName,
        isDefault: true,
        createdAt: 0,
        updatedAt: 0,
      );
      _controller.add(<PortfolioEntity>[created]);
      return 1;
    }
    return _initial.first.id;
  }

  Future<void> dispose() => _controller.close();
}

class _DelayedHoldingsAssetRepository extends Fake implements AssetRepository {
  final Completer<List<AssetEntity>> initial = Completer<List<AssetEntity>>();

  @override
  Stream<List<AssetEntity>> observeForPortfolio(int portfolioId) =>
      Stream<List<AssetEntity>>.fromFuture(initial.future);
}

class _DelayedHoldingsLiabilityRepository extends Fake
    implements LiabilityRepository {
  final Completer<List<LiabilityEntity>> initial =
      Completer<List<LiabilityEntity>>();

  @override
  Stream<List<LiabilityEntity>> observeForPortfolio(int portfolioId) =>
      Stream<List<LiabilityEntity>>.fromFuture(initial.future);
}

class _MultiPortfolioAssetRepository extends Fake implements AssetRepository {
  final Map<int, Completer<List<AssetEntity>>> completers =
      <int, Completer<List<AssetEntity>>>{
        1: Completer<List<AssetEntity>>(),
        2: Completer<List<AssetEntity>>(),
      };

  @override
  Stream<List<AssetEntity>> observeForPortfolio(int portfolioId) =>
      Stream<List<AssetEntity>>.fromFuture(completers[portfolioId]!.future);
}

class _MultiPortfolioLiabilityRepository extends Fake
    implements LiabilityRepository {
  final Map<int, Completer<List<LiabilityEntity>>> completers =
      <int, Completer<List<LiabilityEntity>>>{
        1: Completer<List<LiabilityEntity>>(),
        2: Completer<List<LiabilityEntity>>(),
      };

  @override
  Stream<List<LiabilityEntity>> observeForPortfolio(int portfolioId) =>
      Stream<List<LiabilityEntity>>.fromFuture(completers[portfolioId]!.future);
}

class _DecoupledFreshPortfolioRepository extends Fake
    implements PortfolioRepository {
  final StreamController<List<PortfolioEntity>> controller =
      StreamController<List<PortfolioEntity>>.broadcast();
  final Completer<int> ensureCompleter = Completer<int>();
  int ensureCalls = 0;

  @override
  Stream<List<PortfolioEntity>> observeAll() async* {
    yield const <PortfolioEntity>[];
    yield* controller.stream;
  }

  @override
  Future<int> ensureDefaultPortfolio([String defaultName = 'My Portfolio']) {
    ensureCalls++;
    return ensureCompleter.future;
  }

  Future<void> dispose() => controller.close();
}

class _SequencedFxRepository extends Fake implements FxRepository {
  int ensureFreshCalls = 0;
  Completer<Result<void>>? refreshCompleter;
  int refreshCalls = 0;

  @override
  Stream<CurrencyConverter> get converter =>
      Stream<CurrencyConverter>.value(const CurrencyConverter.empty());

  @override
  Future<Result<void>> ensureFreshRates([int maxAgeMillis = 0]) async {
    ensureFreshCalls++;
    return Result<void>.success(null);
  }

  @override
  Future<Result<void>> refreshRates() {
    refreshCalls++;
    return refreshCompleter?.future ??
        Future<Result<void>>.value(Result<void>.success(null));
  }
}

class _OverlappingPriceAssetRepository extends _DelayedHoldingsAssetRepository {
  int refreshPriceCalls = 0;
  bool fxWasStillPendingWhenPricesStarted = false;
  Completer<Result<void>>? observedFxCompleter;

  @override
  Future<PriceRefreshResult> refreshAllPrices(int portfolioId) async {
    refreshPriceCalls++;
    fxWasStillPendingWhenPricesStarted =
        observedFxCompleter != null && !observedFxCompleter!.isCompleted;
    return const PriceRefreshResult(updated: 1, failed: 0, total: 1);
  }
}

class _BatchPositionDb extends Fake implements Database {
  int directRawUpdates = 0;
  int batchCommits = 0;
  int queuedRawUpdates = 0;

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) => action(_BatchPositionTxn(this));
}

class _BatchPositionTxn extends Fake implements Transaction {
  _BatchPositionTxn(this._db);

  final _BatchPositionDb _db;

  @override
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) async {
    _db.directRawUpdates++;
    return 1;
  }

  @override
  Batch batch() => _BatchPositionBatch(_db);
}

class _BatchPositionBatch extends Fake implements Batch {
  _BatchPositionBatch(this._db);

  final _BatchPositionDb _db;

  @override
  void rawUpdate(String sql, [List<Object?>? arguments]) {
    _db.queuedRawUpdates++;
  }

  @override
  Future<List<Object?>> commit({
    bool? exclusive,
    bool? noResult,
    bool? continueOnError,
  }) async {
    _db.batchCommits++;
    return const <Object?>[];
  }
}

class _FakeContainer extends Fake implements AppContainer {
  _FakeContainer({
    required this.settingsRepository,
    required this.appLock,
    required this.portfolioRepository,
    required this.assetRepository,
    required this.liabilityRepository,
    required this.fxRepository,
  });

  @override
  final SettingsRepository settingsRepository;
  @override
  DateTime Function() get clock => DateTime.now;
  @override
  final AppLockCoordinator appLock;
  @override
  final PortfolioRepository portfolioRepository;
  @override
  final AssetRepository assetRepository;
  @override
  final LiabilityRepository liabilityRepository;
  @override
  final FxRepository fxRepository;
  @override
  final PortfolioSnapshotRepository snapshotRepository =
      FakeSnapshotRepository();
  @override
  final BackupRepository backupRepository = _NoopBackupRepository();
  @override
  BiometricAuthenticator get biometricAuthenticator =>
      FakeBiometricAuthenticator();
}

class _NoopBackupRepository extends Fake implements BackupRepository {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AppDatabase.prepareOpen skips DDL index round-trips when already at schemaVersion and enables WAL', () async {
    final _RecordingDatabase upToDate = _RecordingDatabase(
      userVersion: AppDatabase.schemaVersion,
    );
    await AppDatabase.prepareOpen(upToDate);

    expect(
      upToDate.executed.where(
        (String s) => s.toUpperCase().contains('CREATE INDEX'),
      ),
      isEmpty,
    );
    expect(
      upToDate.executed.where(
        (String s) => s.toUpperCase().contains('CREATE TABLE'),
      ),
      isEmpty,
    );
    expect(
      <String>[
        ...upToDate.executed,
        ...upToDate.queried,
      ].any((String s) => s.toUpperCase().contains('JOURNAL_MODE')),
      isTrue,
    );
    expect(
      upToDate.executed.any(
        (String s) =>
            RegExp(r'SYNCHRONOUS\s*=\s*FULL', caseSensitive: false).hasMatch(s),
      ),
      isTrue,
    );
    expect(
      upToDate.executed.any(
        (String s) => RegExp(
          r'SYNCHRONOUS\s*=\s*NORMAL',
          caseSensitive: false,
        ).hasMatch(s),
      ),
      isFalse,
    );

    // Fresh database (version 0) still creates all tables and stamps schemaVersion.
    final _RecordingDatabase fresh = _RecordingDatabase(userVersion: 0);
    await AppDatabase.prepareOpen(fresh);
    expect(fresh.userVersion, AppDatabase.schemaVersion);
    expect(
      fresh.executed.where(
        (String s) => s.toUpperCase().contains('CREATE TABLE'),
      ),
      isNotEmpty,
    );
  });

  test('HomeViewModel skips redundant ensureDefaultPortfolio when a default exists, '
      'waits for initial holdings before clearing loading, and defers ensureFreshRates', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'base_currency': 'USD',
    });
    final SettingsRepository settings = SettingsRepository(
      await SharedPreferences.getInstance(),
    );
    addTearDown(settings.dispose);

    final _CountingPortfolioRepository portfolios =
        _CountingPortfolioRepository(const <PortfolioEntity>[
          PortfolioEntity(
            id: 1,
            name: 'Personal',
            isDefault: true,
            createdAt: 0,
            updatedAt: 0,
          ),
        ]);
    addTearDown(portfolios.dispose);
    final _DelayedHoldingsAssetRepository assets =
        _DelayedHoldingsAssetRepository();
    final _DelayedHoldingsLiabilityRepository liabilities =
        _DelayedHoldingsLiabilityRepository();
    final _SequencedFxRepository fx = _SequencedFxRepository();

    final List<HomeState> emitted = <HomeState>[];
    final HomeViewModel vm = HomeViewModel(
      settingsRepository: settings,
      portfolioRepository: portfolios,
      assetRepository: assets,
      liabilityRepository: liabilities,
      fxRepository: fx,
    );
    addTearDown(vm.dispose);
    vm.addListener(() => emitted.add(vm.state));

    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    // Default portfolio already exists -> no redundant ensureDefaultPortfolio query.
    expect(portfolios.ensureDefaultCalls, 0);
    // Holdings have not emitted yet -> must NOT flash an empty $0 non-loading state,
    // and background FX network check has not contended with initial DB reads yet.
    expect(vm.state.loading, isTrue);
    expect(emitted.where((HomeState s) => !s.loading), isEmpty);
    expect(fx.ensureFreshCalls, 0);

    assets.initial.complete(const <AssetEntity>[
      AssetEntity(
        id: 1,
        portfolioId: 1,
        type: AssetType.cash,
        name: 'Checking',
        currency: 'USD',
        manualValue: 2500,
        createdAt: 0,
        updatedAt: 0,
      ),
    ]);
    await Future<void>.delayed(Duration.zero);
    // Liabilities still pending -> still loading.
    expect(vm.state.loading, isTrue);

    liabilities.initial.complete(const <LiabilityEntity>[
      LiabilityEntity(
        id: 1,
        portfolioId: 1,
        type: LiabilityType.loan,
        name: 'Card',
        currency: 'USD',
        amount: 500,
        createdAt: 0,
        updatedAt: 0,
      ),
    ]);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    // First non-loading state already carries final net worth ($2,000), zero $0 flash!
    final List<HomeState> readyStates = emitted
        .where((HomeState s) => !s.loading)
        .toList();
    expect(readyStates, isNotEmpty);
    expect(readyStates.first.summary.netWorth, 2000);
    expect(fx.ensureFreshCalls, 1);
  });

  test('HomeViewModel publishes loading state with new active portfolio and live settings during portfolio switch', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'base_currency': 'USD',
    });
    final SettingsRepository settings = SettingsRepository(
      await SharedPreferences.getInstance(),
    );
    addTearDown(settings.dispose);

    final _CountingPortfolioRepository portfolios =
        _CountingPortfolioRepository(const <PortfolioEntity>[
          PortfolioEntity(
            id: 1,
            name: 'Personal',
            isDefault: true,
            createdAt: 0,
            updatedAt: 0,
          ),
          PortfolioEntity(
            id: 2,
            name: 'Retirement',
            isDefault: false,
            createdAt: 0,
            updatedAt: 0,
          ),
        ]);
    addTearDown(portfolios.dispose);
    final _MultiPortfolioAssetRepository assets =
        _MultiPortfolioAssetRepository();
    final _MultiPortfolioLiabilityRepository liabilities =
        _MultiPortfolioLiabilityRepository();
    final _SequencedFxRepository fx = _SequencedFxRepository();

    final HomeViewModel vm = HomeViewModel(
      settingsRepository: settings,
      portfolioRepository: portfolios,
      assetRepository: assets,
      liabilityRepository: liabilities,
      fxRepository: fx,
    );
    addTearDown(vm.dispose);

    assets.completers[1]!.complete(const <AssetEntity>[
      AssetEntity(
        id: 1,
        portfolioId: 1,
        type: AssetType.cash,
        name: 'Checking',
        currency: 'USD',
        manualValue: 2500,
        createdAt: 0,
        updatedAt: 0,
      ),
    ]);
    liabilities.completers[1]!.complete(const <LiabilityEntity>[
      LiabilityEntity(
        id: 1,
        portfolioId: 1,
        type: LiabilityType.loan,
        name: 'Card',
        currency: 'USD',
        amount: 500,
        createdAt: 0,
        updatedAt: 0,
      ),
    ]);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(vm.state.loading, isFalse);
    expect(vm.state.activePortfolio?.id, 1);
    expect(vm.state.summary.netWorth, 2000);
    expect(vm.state.hideBalances, isFalse);

    // Switch to portfolio 2 while its holdings queries are still pending.
    vm.selectPortfolio(2);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(vm.state.loading, isTrue);
    expect(vm.state.activePortfolio?.id, 2);

    // Privacy toggle updates immediately even while portfolio 2 holdings load.
    vm.toggleHideBalances();
    await Future<void>.delayed(Duration.zero);
    expect(vm.state.loading, isTrue);
    expect(vm.state.hideBalances, isTrue);

    assets.completers[2]!.complete(const <AssetEntity>[
      AssetEntity(
        id: 2,
        portfolioId: 2,
        type: AssetType.cash,
        name: 'IRA',
        currency: 'USD',
        manualValue: 9000,
        createdAt: 0,
        updatedAt: 0,
      ),
    ]);
    liabilities.completers[2]!.complete(const <LiabilityEntity>[
      LiabilityEntity(
        id: 2,
        portfolioId: 2,
        type: LiabilityType.loan,
        name: 'Margin',
        currency: 'USD',
        amount: 1000,
        createdAt: 0,
        updatedAt: 0,
      ),
    ]);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(vm.state.loading, isFalse);
    expect(vm.state.activePortfolio?.id, 2);
    expect(vm.state.hideBalances, isTrue);
    expect(vm.state.summary.netWorth, 8000);
  });

  test('HomeViewModel waits for observeAll and holdings after ensureDefaultPortfolio and handles disposal cleanly', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'base_currency': 'USD',
    });
    final SettingsRepository settings = SettingsRepository(
      await SharedPreferences.getInstance(),
    );
    addTearDown(settings.dispose);

    // Part 1: ensureDefaultPortfolio finishes BEFORE observeAll delivers the row.
    final _DecoupledFreshPortfolioRepository freshPortfolios =
        _DecoupledFreshPortfolioRepository();
    addTearDown(freshPortfolios.dispose);
    final _DelayedHoldingsAssetRepository assets =
        _DelayedHoldingsAssetRepository();
    final _DelayedHoldingsLiabilityRepository liabilities =
        _DelayedHoldingsLiabilityRepository();
    final _SequencedFxRepository fx = _SequencedFxRepository();

    final HomeViewModel vm = HomeViewModel(
      settingsRepository: settings,
      portfolioRepository: freshPortfolios,
      assetRepository: assets,
      liabilityRepository: liabilities,
      fxRepository: fx,
    );
    addTearDown(vm.dispose);

    await Future<void>.delayed(Duration.zero);
    expect(freshPortfolios.ensureCalls, 1);
    expect(vm.state.loading, isTrue);
    expect(fx.ensureFreshCalls, 0);

    // ensureDefaultPortfolio resolves BEFORE observeAll delivers the created row.
    freshPortfolios.ensureCompleter.complete(1);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    // Must NOT mark empty Home ready or start FX prematurely!
    expect(vm.state.loading, isTrue);
    expect(fx.ensureFreshCalls, 0);

    // Now observeAll delivers the newly created default portfolio.
    freshPortfolios.controller.add(const <PortfolioEntity>[
      PortfolioEntity(
        id: 1,
        name: 'My Portfolio',
        isDefault: true,
        createdAt: 0,
        updatedAt: 0,
      ),
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(vm.state.loading, isTrue);
    expect(vm.state.activePortfolio?.id, 1);
    expect(fx.ensureFreshCalls, 0);

    assets.initial.complete(const <AssetEntity>[]);
    liabilities.initial.complete(const <LiabilityEntity>[]);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(vm.state.loading, isFalse);
    expect(vm.state.activePortfolio?.id, 1);
    expect(fx.ensureFreshCalls, 1);

    // Part 2: Disposing while ensureDefaultPortfolio is pending must not notify after dispose.
    final _DecoupledFreshPortfolioRepository pendingCreate =
        _DecoupledFreshPortfolioRepository();
    addTearDown(pendingCreate.dispose);
    int postDisposeNotifications = 0;
    bool disposed = false;
    final HomeViewModel disposableVm = HomeViewModel(
      settingsRepository: settings,
      portfolioRepository: pendingCreate,
      assetRepository: _DelayedHoldingsAssetRepository(),
      liabilityRepository: _DelayedHoldingsLiabilityRepository(),
      fxRepository: _SequencedFxRepository(),
    );
    disposableVm.addListener(() {
      if (disposed) postDisposeNotifications++;
    });
    await Future<void>.delayed(Duration.zero);
    expect(pendingCreate.ensureCalls, 1);

    disposed = true;
    disposableVm.dispose();
    pendingCreate.ensureCompleter.complete(1);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(postDisposeNotifications, 0);
  });

  testWidgets(
    'OkanzoBootstrap renders LockScreen and prompts biometric immediately while database is still opening',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'base_currency': 'USD',
        'app_lock_enabled': true,
        'last_seen_version': AppReleaseNotes.currentVersion,
      });
      final SettingsRepository settings = SettingsRepository(
        await SharedPreferences.getInstance(),
      );
      addTearDown(settings.dispose);

      final FakeBiometricAuthenticator authenticator =
          FakeBiometricAuthenticator()..result = BiometricResult.cancelled;
      final AppLockCoordinator appLock = AppLockCoordinator(
        authenticator: authenticator,
      );
      addTearDown(appLock.dispose);

      final Completer<AppContainer> containerCompleter =
          Completer<AppContainer>();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      await tester.pumpWidget(
        OkanzoBootstrap(
          settingsRepository: settings,
          appLock: appLock,
          containerFuture: containerCompleter.future,
        ),
      );
      await tester.pump();
      await tester.pump();

      // Even before SQLCipher finishes opening, LockScreen is painted and biometrics prompted!
      expect(find.byType(LockScreen), findsOneWidget);
      expect(find.byType(AppShell), findsNothing);
      expect(authenticator.reasons, hasLength(1));

      // Now unlock and finish opening the database -> transitions seamlessly into AppShell.
      appLock.markUnlocked();
      final _CountingPortfolioRepository portfolios =
          _CountingPortfolioRepository(const <PortfolioEntity>[
            PortfolioEntity(
              id: 1,
              name: 'Personal',
              isDefault: true,
              createdAt: 0,
              updatedAt: 0,
            ),
          ]);
      addTearDown(portfolios.dispose);
      final _DelayedHoldingsAssetRepository assets =
          _DelayedHoldingsAssetRepository()
            ..initial.complete(const <AssetEntity>[]);
      final _DelayedHoldingsLiabilityRepository liabilities =
          _DelayedHoldingsLiabilityRepository()
            ..initial.complete(const <LiabilityEntity>[]);
      containerCompleter.complete(
        _FakeContainer(
          settingsRepository: settings,
          appLock: appLock,
          portfolioRepository: portfolios,
          assetRepository: assets,
          liabilityRepository: liabilities,
          fxRepository: _SequencedFxRepository(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AppShell), findsOneWidget);
      expect(find.byType(LockScreen), findsNothing);

      // Re-mounting a fresh OkanzoBootstrap instance (e.g. relaunch test) does not collide GlobalKeys.
      await tester.pumpWidget(
        OkanzoBootstrap(
          key: UniqueKey(),
          settingsRepository: settings,
          appLock: appLock,
          containerFuture: containerCompleter.future,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AppShell), findsOneWidget);
    },
  );

  testWidgets(
    'OkanzoApp caches ThemeData and skips MaterialApp rebuilds on non-root settings',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'base_currency': 'USD',
        'last_seen_version': AppReleaseNotes.currentVersion,
        'guided_tour_seen': true,
      });
      final SettingsRepository settings = SettingsRepository(
        await SharedPreferences.getInstance(),
      );
      addTearDown(settings.dispose);
      final AppLockCoordinator appLock = AppLockCoordinator(
        authenticator: FakeBiometricAuthenticator(),
      );
      addTearDown(appLock.dispose);

      expect(
        identical(
          buildTheme(brightness: Brightness.dark, appTheme: AppTheme.midnight),
          buildTheme(brightness: Brightness.dark, appTheme: AppTheme.midnight),
        ),
        isTrue,
      );

      await tester.pumpWidget(
        OkanzoApp(
          settingsRepository: settings,
          appLock: appLock,
          isDatabaseReady: false,
        ),
      );
      await tester.pump();

      final MaterialApp initialApp = tester.widget<MaterialApp>(
        find.byType(MaterialApp),
      );

      // Non-root settings must NOT rebuild MaterialApp.
      await settings.setHideBalances(true);
      await settings.setBaseCurrency('EUR');
      await settings.setSimpleNetWorth(true);
      await settings.setSelectedPortfolioId(2);
      await tester.pumpAndSettle();
      expect(
        identical(
          tester.widget<MaterialApp>(find.byType(MaterialApp)),
          initialApp,
        ),
        isTrue,
      );

      // Root appearance changes MUST rebuild MaterialApp with updated ThemeMode.
      await settings.setAppearanceMode(AppThemeMode.dark);
      await tester.pumpAndSettle();
      final MaterialApp darkApp = tester.widget<MaterialApp>(
        find.byType(MaterialApp),
      );
      expect(identical(darkApp, initialApp), isFalse);
      expect(darkApp.themeMode, ThemeMode.dark);
    },
  );

  test('HomeViewModel memoizes groups and trend across UI-only toggles and overlaps refresh network calls', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'base_currency': 'USD',
    });
    final SettingsRepository settings = SettingsRepository(
      await SharedPreferences.getInstance(),
    );
    addTearDown(settings.dispose);

    final _CountingPortfolioRepository portfolios =
        _CountingPortfolioRepository(const <PortfolioEntity>[
          PortfolioEntity(
            id: 1,
            name: 'Main',
            isDefault: true,
            createdAt: 0,
            updatedAt: 0,
          ),
        ]);
    addTearDown(portfolios.dispose);
    final Completer<Result<void>> fxCompleter = Completer<Result<void>>();
    final _SequencedFxRepository fx = _SequencedFxRepository()
      ..refreshCompleter = fxCompleter;
    final _OverlappingPriceAssetRepository assets =
        _OverlappingPriceAssetRepository()
          ..observedFxCompleter = fxCompleter
          ..initial.complete(const <AssetEntity>[
            AssetEntity(
              id: 1,
              portfolioId: 1,
              type: AssetType.cash,
              name: 'Cash',
              currency: 'USD',
              manualValue: 1000,
              createdAt: 0,
              updatedAt: 0,
            ),
          ]);
    final _DelayedHoldingsLiabilityRepository liabilities =
        _DelayedHoldingsLiabilityRepository()
          ..initial.complete(const <LiabilityEntity>[]);
    final FakeSnapshotRepository snapshots = FakeSnapshotRepository();
    addTearDown(snapshots.dispose);

    final HomeViewModel vm = HomeViewModel(
      settingsRepository: settings,
      portfolioRepository: portfolios,
      assetRepository: assets,
      liabilityRepository: liabilities,
      fxRepository: fx,
      snapshotRepository: snapshots,
    );
    addTearDown(vm.dispose);

    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    final HomeState before = vm.state;
    expect(before.loading, isFalse);

    // Toggling hideBalances and simpleNetWorth must reuse memoized groups & trendSeries.
    vm.toggleHideBalances();
    await settings.setSimpleNetWorth(true);
    await Future<void>.delayed(Duration.zero);
    final HomeState after = vm.state;
    expect(after.hideBalances, isTrue);
    expect(after.simpleNetWorth, isTrue);
    expect(identical(after.assetGroups, before.assetGroups), isTrue);
    expect(identical(after.liabilityGroups, before.liabilityGroups), isTrue);
    expect(identical(after.trendSeries, before.trendSeries), isTrue);

    // Pull-to-refresh starts quote fetching before FX finishes.
    final Future<void> refreshFuture = vm.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(assets.refreshPriceCalls, 1);
    expect(assets.fxWasStillPendingWhenPricesStarted, isTrue);
    fxCompleter.complete(Result<void>.success(null));
    await refreshFuture;
  });

  test('StatisticsViewModel memoizes holdings breakdown across range and A&L toggles', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'base_currency': 'USD',
    });
    final SettingsRepository settings = SettingsRepository(
      await SharedPreferences.getInstance(),
    );
    addTearDown(settings.dispose);

    final _CountingPortfolioRepository portfolios =
        _CountingPortfolioRepository(const <PortfolioEntity>[
          PortfolioEntity(
            id: 1,
            name: 'Main',
            isDefault: true,
            createdAt: 0,
            updatedAt: 0,
          ),
        ]);
    addTearDown(portfolios.dispose);
    final _DelayedHoldingsAssetRepository assets =
        _DelayedHoldingsAssetRepository()
          ..initial.complete(const <AssetEntity>[
            AssetEntity(
              id: 1,
              portfolioId: 1,
              type: AssetType.cash,
              name: 'Cash',
              currency: 'USD',
              manualValue: 5000,
              createdAt: 0,
              updatedAt: 0,
            ),
          ]);
    final _DelayedHoldingsLiabilityRepository liabilities =
        _DelayedHoldingsLiabilityRepository()
          ..initial.complete(const <LiabilityEntity>[
            LiabilityEntity(
              id: 1,
              portfolioId: 1,
              type: LiabilityType.loan,
              name: 'Loan',
              currency: 'USD',
              amount: 1000,
              createdAt: 0,
              updatedAt: 0,
            ),
          ]);
    final FakeSnapshotRepository snapshots = FakeSnapshotRepository();
    addTearDown(snapshots.dispose);
    snapshots.setSnapshots(1, <PortfolioSnapshotEntity>[
      const PortfolioSnapshotEntity(
        portfolioId: 1,
        snapshotDate: '2026-01-01',
        totalAssets: 4000,
        totalLiabilities: 1000,
        netWorth: 3000,
        baseCurrency: 'USD',
        updatedAt: 1,
      ),
      const PortfolioSnapshotEntity(
        portfolioId: 1,
        snapshotDate: '2026-06-01',
        totalAssets: 5000,
        totalLiabilities: 1000,
        netWorth: 4000,
        baseCurrency: 'USD',
        updatedAt: 2,
      ),
    ]);

    final StatisticsViewModel vm = StatisticsViewModel(
      settingsRepository: settings,
      portfolioRepository: portfolios,
      assetRepository: assets,
      liabilityRepository: liabilities,
      fxRepository: _SequencedFxRepository(),
      snapshotRepository: snapshots,
    );
    addTearDown(vm.dispose);

    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    final StatisticsState initial = vm.state;
    vm.setTrendRange(TrendRange.all);
    final StatisticsState allRange = vm.state;
    expect(identical(allRange.assetsByType, initial.assetsByType), isTrue);
    expect(
      identical(allRange.liabilitiesByType, initial.liabilitiesByType),
      isTrue,
    );
    expect(
      identical(allRange.trendSeries.allPoints, initial.trendSeries.allPoints),
      isTrue,
    );

    vm.toggleTrendBreakdown();
    final StatisticsState toggled = vm.state;
    expect(identical(toggled.assetsByType, allRange.assetsByType), isTrue);
    expect(identical(toggled.trendSeries, allRange.trendSeries), isTrue);
  });

  test('AssetDao and LiabilityDao batch updatePositions in one Batch.commit and skip empty lists', () async {
    final _BatchPositionDb db = _BatchPositionDb();
    final AppDatabase appDb = AppDatabase(db);
    final AssetDao assetDao = AssetDao(appDb);
    final LiabilityDao liabilityDao = LiabilityDao(appDb);

    await assetDao.updatePositions(const <int>[]);
    await liabilityDao.updatePositions(const <int>[]);
    expect(db.batchCommits, 0);

    await assetDao.updatePositions(const <int>[10, 20, 30]);
    await liabilityDao.updatePositions(const <int>[1, 2]);
    expect(db.directRawUpdates, 0);
    expect(db.batchCommits, 2);
    expect(db.queuedRawUpdates, 5);
  });

  testWidgets(
    'NetWorthTrendCard isolates static base curve from scrub overlay repaints',
    (WidgetTester tester) async {
      final TrendSeries series = buildTrendSeries(
        snapshots: <PortfolioSnapshotEntity>[
          for (int day = 1; day <= 30; day++)
            PortfolioSnapshotEntity(
              portfolioId: 1,
              snapshotDate: '2026-11-${day.toString().padLeft(2, '0')}',
              totalAssets: 10000 + day * 250.0,
              totalLiabilities: 2000,
              netWorth: 8000 + day * 250.0,
              baseCurrency: 'USD',
              updatedAt: day,
            ),
        ],
        displayCurrency: 'USD',
        converter: const CurrencyConverter.empty(),
        range: TrendRange.oneMonth,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(brightness: Brightness.light),
          home: Scaffold(
            body: NetWorthTrendCard(
              series: series,
              hideBalances: false,
              simpleNetWorth: false,
              showBreakdownSeries: true,
              now: DateTime(2026, 11, 30),
              onRangeChanged: (_) {},
              onToggleBreakdownSeries: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Finder canvasFinder = find.byKey(
        const ValueKey<String>('trend-chart-canvas'),
      );
      final List<CustomPaint> beforePaints = tester
          .widgetList<CustomPaint>(
            find.descendant(
              of: canvasFinder,
              matching: find.byType(CustomPaint),
            ),
          )
          .toList();
      expect(beforePaints, hasLength(2));
      final CustomPainter beforeBase = beforePaints.first.painter!;
      final CustomPainter beforeOverlay = beforePaints.last.painter!;

      // Tap near left edge to scrub/pin an earlier snapshot.
      final Offset tapPos =
          tester.getTopLeft(canvasFinder) + const Offset(20, 80);
      await tester.tapAt(tapPos);
      await tester.pump();

      final List<CustomPaint> afterPaints = tester
          .widgetList<CustomPaint>(
            find.descendant(
              of: canvasFinder,
              matching: find.byType(CustomPaint),
            ),
          )
          .toList();
      expect(afterPaints, hasLength(2));
      // Base chart layer MUST NOT repaint during scrubbing; overlay DOES repaint.
      expect(afterPaints.first.painter!.shouldRepaint(beforeBase), isFalse);
      expect(afterPaints.last.painter!.shouldRepaint(beforeOverlay), isTrue);
    },
  );

  testWidgets(
    'Currency picker renders 160+ options lazily without eager full-list layout',
    (WidgetTester tester) async {
      expect(CurrencyUtil.pickerCurrencies.length, greaterThan(100));
      String? picked;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(brightness: Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => TextButton(
                onPressed: () async {
                  picked = await showCurrencyPickerDialog(
                    context,
                    selected: 'USD',
                  );
                },
                child: const Text('Open picker'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();

      // Lazy viewport mounts only visible tiles + cache extent, far fewer than all currencies.
      final int mountedTiles = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .length;
      expect(mountedTiles, greaterThan(0));
      expect(mountedTiles, lessThan(30));

      // Searching still finds a deep non-common currency accurately.
      await tester.enterText(find.byType(TextField), 'KZT');
      await tester.pump();
      expect(find.text('KZT — Kazakhstani Tenge'), findsOneWidget);
      await tester.tap(find.text('KZT — Kazakhstani Tenge'));
      await tester.pumpAndSettle();
      expect(picked, 'KZT');
    },
  );
}
