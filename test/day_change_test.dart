import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:okanzo/data/local/dao/asset_dao.dart';
import 'package:okanzo/data/local/dao/liability_dao.dart';
import 'package:okanzo/data/local/dao/portfolio_dao.dart';
import 'package:okanzo/data/local/dao/portfolio_snapshot_dao.dart';
import 'package:okanzo/data/local/entity/asset_entity.dart';
import 'package:okanzo/data/local/entity/liability_entity.dart';
import 'package:okanzo/data/local/entity/portfolio_entity.dart';
import 'package:okanzo/data/local/entity/portfolio_snapshot_entity.dart';
import 'package:okanzo/data/remote/stock/stock_price_service.dart';
import 'package:okanzo/data/repository/asset_repository.dart';
import 'package:okanzo/data/repository/currency_converter.dart';
import 'package:okanzo/data/repository/fx_repository.dart';
import 'package:okanzo/data/repository/liability_repository.dart';
import 'package:okanzo/data/repository/portfolio_repository.dart';
import 'package:okanzo/data/repository/portfolio_snapshot_repository.dart';
import 'package:okanzo/data/repository/settings_repository.dart';
import 'package:okanzo/di/app_container.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/domain/model/holding_schedule.dart';
import 'package:okanzo/domain/model/liability_type.dart';
import 'package:okanzo/domain/model/release_notes.dart';
import 'package:okanzo/ui/home/home_view_model.dart';
import 'package:okanzo/ui/navigation/app_shell.dart';
import 'package:okanzo/ui/portfolio/portfolio_list_view_model.dart';
import 'package:okanzo/ui/statistics/statistics_view_model.dart';
import 'package:okanzo/util/result.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_snapshot_repository.dart';

const PortfolioEntity _personal = PortfolioEntity(
  id: 1,
  name: 'Personal',
  isDefault: true,
  createdAt: 0,
  updatedAt: 0,
);

const PortfolioEntity _family = PortfolioEntity(
  id: 2,
  name: 'Family',
  isDefault: false,
  createdAt: 0,
  updatedAt: 0,
);

/// Buys 200 units for 20,000 on the 1st of every month.
const AssetEntity _fund = AssetEntity(
  id: 1,
  portfolioId: 1,
  type: AssetType.mutualFund,
  name: 'Index fund',
  currency: 'USD',
  symbol: 'FUND',
  quantity: 0,
  lastPrice: 100,
  schedule: HoldingSchedule(
    type: ScheduleType.sip,
    startDate: '2024-05-01',
    contributionAmount: 20000,
    durationValue: 12,
  ),
  createdAt: 0,
  updatedAt: 0,
);

/// Repays 1,000 on the 1st of every month, without interest.
const LiabilityEntity _loan = LiabilityEntity(
  id: 1,
  portfolioId: 1,
  type: LiabilityType.loan,
  name: 'Car loan',
  currency: 'USD',
  amount: 12000,
  schedule: HoldingSchedule(
    type: ScheduleType.loanEmi,
    startDate: '2024-05-01',
    emiAmount: 1000,
    durationValue: 12,
  ),
  createdAt: 0,
  updatedAt: 0,
);

const AssetEntity _cash = AssetEntity(
  id: 2,
  portfolioId: 2,
  type: AssetType.cash,
  name: 'Cash',
  currency: 'USD',
  manualValue: 500,
  createdAt: 0,
  updatedAt: 0,
);

/// Both schedules move at the midnight between these two moments. They are in
/// the past so that a value worked out for the real today is always different.
final DateTime _lastEvening = DateTime(2024, 5, 31, 22);
final DateTime _nextMorning = DateTime(2024, 6, 1, 8);

/// The database, in memory. Counts every call so a test can tell whether
/// returning to the app touched it.
class _Database {
  final List<PortfolioSnapshotEntity> history = <PortfolioSnapshotEntity>[];
  final StreamController<void> historyChanges =
      StreamController<void>.broadcast();
  int calls = 0;

  List<(String, int, double)> get savedNetWorth => <(String, int, double)>[
    for (final PortfolioSnapshotEntity row in history)
      (row.snapshotDate, row.portfolioId, row.netWorth),
  ];
}

class _PortfolioDao extends Fake implements PortfolioDao {
  _PortfolioDao(this._database);

  final _Database _database;

  @override
  Stream<List<PortfolioEntity>> observeAll() =>
      Stream<List<PortfolioEntity>>.fromFuture(getAll());

  @override
  Future<List<PortfolioEntity>> getAll() async {
    _database.calls++;
    return const <PortfolioEntity>[_personal, _family];
  }

  @override
  Future<PortfolioEntity?> getById(int id) async =>
      (await getAll()).where((PortfolioEntity p) => p.id == id).firstOrNull;
}

class _AssetDao extends Fake implements AssetDao {
  _AssetDao(this._database);

  final _Database _database;

  @override
  Stream<List<AssetEntity>> observeForPortfolio(int portfolioId) =>
      Stream<List<AssetEntity>>.fromFuture(getForPortfolio(portfolioId));

  @override
  Future<List<AssetEntity>> getForPortfolio(int portfolioId) async {
    _database.calls++;
    return <AssetEntity>[portfolioId == _personal.id ? _fund : _cash];
  }
}

class _LiabilityDao extends Fake implements LiabilityDao {
  _LiabilityDao(this._database);

  final _Database _database;

  @override
  Stream<List<LiabilityEntity>> observeForPortfolio(int portfolioId) =>
      Stream<List<LiabilityEntity>>.fromFuture(getForPortfolio(portfolioId));

  @override
  Future<List<LiabilityEntity>> getForPortfolio(int portfolioId) async {
    _database.calls++;
    return <LiabilityEntity>[if (portfolioId == _personal.id) _loan];
  }
}

class _SnapshotDao extends Fake implements PortfolioSnapshotDao {
  _SnapshotDao(this._database);

  final _Database _database;

  @override
  Stream<List<PortfolioSnapshotEntity>> observeForPortfolio(
    int portfolioId,
  ) async* {
    yield await getForPortfolio(portfolioId);
    await for (final void _ in _database.historyChanges.stream) {
      yield await getForPortfolio(portfolioId);
    }
  }

  @override
  Future<List<PortfolioSnapshotEntity>> getForPortfolio(int portfolioId) async {
    _database.calls++;
    return <PortfolioSnapshotEntity>[
      for (final PortfolioSnapshotEntity row in _database.history)
        if (row.portfolioId == portfolioId) row,
    ];
  }

  @override
  Future<PortfolioSnapshotEntity?> getForPortfolioOnDate(
    int portfolioId,
    String snapshotDate,
  ) async => (await getForPortfolio(portfolioId))
      .where((PortfolioSnapshotEntity row) => row.snapshotDate == snapshotDate)
      .firstOrNull;

  @override
  Future<void> upsert(PortfolioSnapshotEntity snapshot) async {
    _database.calls++;
    _database.history
      ..removeWhere(
        (PortfolioSnapshotEntity row) =>
            row.portfolioId == snapshot.portfolioId &&
            row.snapshotDate == snapshot.snapshotDate,
      )
      ..add(snapshot);
    _database.historyChanges.add(null);
  }
}

class _FailingHistory extends FakeSnapshotRepository {
  @override
  Future<void> recordAllPortfolios() async => throw StateError('Disk full');

  @override
  Future<void> recordForPortfolio(int portfolioId) async =>
      throw StateError('Disk full');
}

class _Rates extends Fake implements FxRepository {
  @override
  Stream<CurrencyConverter> get converter =>
      Stream<CurrencyConverter>.value(const CurrencyConverter.empty());

  @override
  Future<CurrencyConverter> currentConverter() async =>
      const CurrencyConverter.empty();

  @override
  Future<Result<void>> ensureFreshRates([int maxAgeMillis = 0]) async =>
      Result<void>.success(null);
}

class _Prices extends Fake implements StockPriceService {}

/// Real repositories over the in-memory database, on a clock the test controls.
class _Container extends Fake implements AppContainer {
  _Container(this.settingsRepository);

  final _Database memory = _Database();
  DateTime now = _lastEvening;

  @override
  DateTime Function() get clock =>
      () => now;

  @override
  final SettingsRepository settingsRepository;

  @override
  final FxRepository fxRepository = _Rates();

  @override
  late final PortfolioRepository portfolioRepository = PortfolioRepository(
    _PortfolioDao(memory),
  );

  @override
  late final AssetRepository assetRepository = AssetRepository(
    _AssetDao(memory),
    _Prices(),
    fxRepository,
  );

  @override
  late final LiabilityRepository liabilityRepository = LiabilityRepository(
    _LiabilityDao(memory),
  );

  @override
  late PortfolioSnapshotRepository snapshotRepository =
      PortfolioSnapshotRepository(
        snapshotDao: _SnapshotDao(memory),
        portfolioDao: _PortfolioDao(memory),
        assetDao: _AssetDao(memory),
        liabilityDao: _LiabilityDao(memory),
        fxRepository: fxRepository,
        settingsRepository: settingsRepository,
        clock: clock,
      );
}

HomeViewModel _homeViewModel(_Container container) => HomeViewModel(
  settingsRepository: container.settingsRepository,
  portfolioRepository: container.portfolioRepository,
  assetRepository: container.assetRepository,
  liabilityRepository: container.liabilityRepository,
  fxRepository: container.fxRepository,
  snapshotRepository: container.snapshotRepository,
  clock: container.clock,
);

StatisticsViewModel _statisticsViewModel(_Container container) =>
    StatisticsViewModel(
      settingsRepository: container.settingsRepository,
      portfolioRepository: container.portfolioRepository,
      assetRepository: container.assetRepository,
      liabilityRepository: container.liabilityRepository,
      fxRepository: container.fxRepository,
      snapshotRepository: container.snapshotRepository,
      clock: container.clock,
    );

PortfolioListViewModel _portfoliosViewModel(_Container container) =>
    PortfolioListViewModel(
      settingsRepository: container.settingsRepository,
      portfolioRepository: container.portfolioRepository,
      assetRepository: container.assetRepository,
      liabilityRepository: container.liabilityRepository,
      fxRepository: container.fxRepository,
      clock: container.clock,
    );

/// What the view models behind the three tabs have in common.
typedef _Tab = ({
  ChangeNotifier viewModel,
  Object Function() shown,
  double Function() netWorth,
  VoidCallback onAppResumed,
  VoidCallback toggleHideBalances,
});

final Map<String, _Tab Function(_Container)> _tabs =
    <String, _Tab Function(_Container)>{
      'Home': (_Container container) {
        final HomeViewModel home = _homeViewModel(container);
        return (
          viewModel: home,
          shown: () => home.state,
          netWorth: () => home.state.summary.netWorth,
          onAppResumed: home.onAppResumed,
          toggleHideBalances: home.toggleHideBalances,
        );
      },
      'Statistics': (_Container container) {
        final StatisticsViewModel statistics = _statisticsViewModel(container);
        return (
          viewModel: statistics,
          shown: () => statistics.state,
          netWorth: () => statistics.state.netWorth,
          onAppResumed: statistics.onAppResumed,
          toggleHideBalances: statistics.toggleHideBalances,
        );
      },
      'Portfolios': (_Container container) {
        final PortfolioListViewModel portfolios = _portfoliosViewModel(
          container,
        );
        return (
          viewModel: portfolios,
          shown: () => portfolios.rows,
          netWorth: () => portfolios.rows.first.netWorth,
          onAppResumed: portfolios.onAppResumed,
          toggleHideBalances: portfolios.toggleHideBalances,
        );
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Container container;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'base_currency': 'USD',
      'last_seen_version': AppReleaseNotes.currentVersion,
    });
    final SettingsRepository settings = SettingsRepository(
      await SharedPreferences.getInstance(),
    );
    addTearDown(settings.dispose);
    container = _Container(settings);
    addTearDown(container.memory.historyChanges.close);
  });

  late int notifications;

  Future<_Tab> open(String name) async {
    final _Tab tab = _tabs[name]!(container);
    addTearDown(tab.viewModel.dispose);
    await pumpEventQueue();
    notifications = 0;
    tab.viewModel.addListener(() => notifications++);
    return tab;
  }

  for (final String name in _tabs.keys) {
    test('$name moves on, once, when the app returns on a new day', () async {
      final _Tab tab = await open(name);
      expect(tab.netWorth(), 8000);

      container.now = _nextMorning;
      tab.onAppResumed();

      expect(tab.netWorth(), 29000);
      expect(notifications, 1);
    });

    test('$name does nothing when the app returns on the same day', () async {
      final _Tab tab = await open(name);
      final Object shown = tab.shown();
      final int databaseCalls = container.memory.calls;

      container.now = DateTime(2024, 5, 31, 23, 59);
      tab.onAppResumed();
      await pumpEventQueue();

      expect(tab.shown(), same(shown));
      expect(notifications, 0);
      expect(container.memory.calls, databaseCalls);
    });

    test('$name uses the new day for any change after midnight', () async {
      final _Tab tab = await open(name);

      container.now = _nextMorning;
      tab.toggleHideBalances();
      await pumpEventQueue();

      expect(tab.netWorth(), 29000);
    });

    test('$name moves on but saves nothing while history is off', () async {
      await container.settingsRepository.setNetWorthHistoryEnabled(false);
      final _Tab tab = await open(name);

      container.now = _nextMorning;
      tab.onAppResumed();
      await pumpEventQueue();

      expect(tab.netWorth(), 29000);
      expect(container.memory.history, isEmpty);
    });

    test('$name still moves on when history cannot be saved', () async {
      container.snapshotRepository = _FailingHistory();
      final _Tab tab = await open(name);

      container.now = _nextMorning;
      tab.onAppResumed();
      // An error that escaped would fail the test while the queue drains.
      await pumpEventQueue();

      expect(tab.netWorth(), 29000);
    });
  }

  test('Home rows, group totals and net worth are for the same day', () async {
    final HomeViewModel home = _homeViewModel(container);
    addTearDown(home.dispose);
    await pumpEventQueue();

    container.now = _nextMorning;
    home.onAppResumed();

    expect(home.state.assetGroups.single.items.single.convertedValue, 40000);
    expect(home.state.assetGroups.single.total, 40000);
    expect(
      home.state.liabilityGroups.single.items.single.convertedValue,
      11000,
    );
    expect(home.state.liabilityGroups.single.total, 11000);
    expect(home.state.summary.netWorth, 29000);
  });

  test(
    'Home saves every portfolio once for each day the app is used',
    () async {
      final _Tab home = await open('Home');

      container.now = _nextMorning;
      home.onAppResumed();
      await pumpEventQueue();

      expect(container.memory.savedNetWorth, <(String, int, double)>[
        ('2024-05-31', _personal.id, 8000),
        ('2024-05-31', _family.id, 500),
        ('2024-06-01', _personal.id, 29000),
        ('2024-06-01', _family.id, 500),
      ]);

      final int databaseCalls = container.memory.calls;
      home.onAppResumed();
      await pumpEventQueue();
      expect(container.memory.calls, databaseCalls);
    },
  );

  test(
    'Home saves the new day even if a change comes before a resume',
    () async {
      final _Tab home = await open('Home');

      container.now = _nextMorning;
      home.toggleHideBalances();
      await pumpEventQueue();

      expect(
        container.memory.savedNetWorth,
        contains(('2024-06-01', _personal.id, 29000.0)),
      );
    },
  );

  test('Statistics saves the portfolio it shows once for each day', () async {
    final _Tab statistics = await open('Statistics');

    container.now = _nextMorning;
    statistics.onAppResumed();
    await pumpEventQueue();

    expect(container.memory.savedNetWorth, <(String, int, double)>[
      ('2024-05-31', _personal.id, 8000),
      ('2024-06-01', _personal.id, 29000),
    ]);

    final int databaseCalls = container.memory.calls;
    statistics.onAppResumed();
    await pumpEventQueue();
    expect(container.memory.calls, databaseCalls);
  });

  Future<void> openApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppScope(
        container: container,
        child: const MaterialApp(home: AppShell()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> leaveAndReturn(WidgetTester tester) async {
    for (final AppLifecycleState state in const <AppLifecycleState>[
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
  }

  for (final String name in _tabs.keys) {
    testWidgets('the $name tab shows the new day once the app is resumed', (
      WidgetTester tester,
    ) async {
      // A new history record would also refresh the tab, so leave only the
      // resume itself to do it.
      await container.settingsRepository.setNetWorthHistoryEnabled(false);
      await openApp(tester);
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(find.textContaining(r'$20,000'), findsWidgets);

      container.now = _nextMorning;
      await leaveAndReturn(tester);

      expect(find.textContaining(r'$20,000'), findsNothing);
      expect(find.textContaining(r'$40,000'), findsWidgets);
    });
  }

  testWidgets(
    'Home rows and holding details stay on the day of the amount beside them',
    (WidgetTester tester) async {
      Future<void> tap(String key) async {
        await tester.tap(find.byKey(ValueKey<String>(key)));
        await tester.pumpAndSettle();
      }

      Future<void> expectHolding(
        String name, {
        required String amount,
        required Pattern row,
        Pattern? quantity,
      }) async {
        expect(find.text(amount), findsWidgets);
        expect(find.textContaining(row), findsOneWidget);

        await tester.tap(find.text(name));
        await tester.pumpAndSettle();
        final Finder headline = find.byKey(
          const ValueKey<String>('holding-glance-headline-value'),
        );
        expect(tester.widget<Text>(headline).data, amount);
        if (quantity != null) {
          expect(find.textContaining(quantity), findsOneWidget);
        }
        await tap('close-holding-details');
      }

      await openApp(tester);

      // Midnight passes with Home open, so its amounts are still yesterday's.
      container.now = _nextMorning;
      await tap('home-expand-all-toggle');
      await expectHolding(
        _fund.name,
        amount: r'$20,000',
        row: RegExp(r'\b200\b'),
        quantity: RegExp(r'^200\b'),
      );
      await tap('home-liabilities-tab');
      await tap('home-expand-all-toggle');
      await expectHolding(
        _loan.name,
        amount: r'$12,000',
        row: RegExp(r'\b12\b.*left'),
      );

      await leaveAndReturn(tester);
      await expectHolding(
        _loan.name,
        amount: r'$11,000',
        row: RegExp(r'\b11\b.*left'),
      );
      await tap('home-assets-tab');
      await expectHolding(
        _fund.name,
        amount: r'$40,000',
        row: RegExp(r'\b400\b'),
        quantity: RegExp(r'^400\b'),
      );
    },
  );
}
