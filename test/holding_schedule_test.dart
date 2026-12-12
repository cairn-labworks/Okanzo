import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:okanzo/data/backup/backup_mapper.dart';
import 'package:okanzo/data/backup/backup_models.dart';
import 'package:okanzo/data/local/app_database.dart';
import 'package:okanzo/data/local/dao/asset_dao.dart';
import 'package:okanzo/data/local/entity/asset_entity.dart';
import 'package:okanzo/data/local/entity/liability_entity.dart';
import 'package:okanzo/data/remote/stock/chart_response.dart';
import 'package:okanzo/data/remote/stock/stock_price_service.dart';
import 'package:okanzo/data/repository/asset_repository.dart';
import 'package:okanzo/data/repository/currency_converter.dart';
import 'package:okanzo/data/repository/net_worth_calculator.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/domain/model/holding_schedule.dart';
import 'package:okanzo/domain/model/liability_type.dart';
import 'package:okanzo/l10n/app_localizations.dart';
import 'package:okanzo/ui/asset/asset_form_state.dart';
import 'package:okanzo/ui/components/holding_glance_dialog.dart';
import 'package:okanzo/ui/components/schedule_builder_sheet.dart';
import 'package:okanzo/ui/home/category_groups.dart';
import 'package:okanzo/ui/liability/liability_form_state.dart';
import 'package:okanzo/ui/theme/theme.dart';
import 'package:okanzo/util/result.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'helpers/fx_test_helpers.dart';

class _InMemoryAssetDao extends Fake implements AssetDao {
  _InMemoryAssetDao([List<AssetEntity>? initial])
    : assets = List<AssetEntity>.of(initial ?? const <AssetEntity>[]);

  final List<AssetEntity> assets;
  int _nextId = 100;

  @override
  Future<List<AssetEntity>> getForPortfolio(int portfolioId) async =>
      assets.where((AssetEntity a) => a.portfolioId == portfolioId).toList();

  @override
  Future<AssetEntity?> getById(int id) async =>
      assets.where((AssetEntity a) => a.id == id).firstOrNull;

  @override
  Future<int> maxPosition(int portfolioId, AssetType type) async => 0;

  @override
  Future<int> insert(AssetEntity asset) async {
    final int id = asset.id == 0 ? _nextId++ : asset.id;
    assets.add(asset.copyWith(id: id));
    return id;
  }

  @override
  Future<void> update(AssetEntity asset) async {
    final int idx = assets.indexWhere((AssetEntity a) => a.id == asset.id);
    if (idx >= 0) assets[idx] = asset;
  }

  @override
  Future<void> updatePrice(
    int id,
    double price,
    int timestamp, {
    String? currency,
    String? name,
    String? scheduleJson,
  }) async {
    final int idx = assets.indexWhere((AssetEntity a) => a.id == id);
    if (idx >= 0) {
      assets[idx] = assets[idx].copyWith(
        lastPrice: price,
        lastPriceTimestamp: timestamp,
        currency: currency,
        name: name,
        schedule: scheduleJson != null
            ? HoldingSchedule.tryFromJsonString(scheduleJson)
            : null,
        updatedAt: timestamp,
      );
    }
  }

  @override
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
  }) async {
    for (final update in updates) {
      await updatePrice(
        update.id,
        update.price,
        update.timestamp,
        currency: update.currency,
        name: update.name,
        scheduleJson: update.scheduleJson,
      );
    }
    return updates.length;
  }
}

class _MigrationFakeDb extends Fake implements Database {
  _MigrationFakeDb({required this.version});

  int version;
  final List<String> executed = <String>[];

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    executed.add(sql);
    final RegExpMatch? match = RegExp(r'PRAGMA user_version = (\d+)')
        .firstMatch(sql);
    if (match != null) version = int.parse(match.group(1)!);
  }

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async {
    if (sql == 'PRAGMA user_version') {
      return <Map<String, Object?>>[
        <String, Object?>{'user_version': version},
      ];
    }
    return const <Map<String, Object?>>[];
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) => action(_MigrationFakeTxn(this));
}

class _MigrationFakeTxn extends Fake implements Transaction {
  _MigrationFakeTxn(this._db);

  final _MigrationFakeDb _db;

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) =>
      _db.execute(sql, arguments);
}

Widget _wrapApp(Widget home) => MaterialApp(
  theme: buildTheme(brightness: Brightness.light),
  darkTheme: buildTheme(brightness: Brightness.dark),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: home,
);

void main() {
  group('ScheduleCalculator - Fixed Deposit (FD)', () {
    test('accrues quarterly compound interest and caps at maturity', () {
      const HoldingSchedule schedule = HoldingSchedule(
        type: ScheduleType.fixedDeposit,
        startDate: '2025-12-09',
        annualRatePercent: 7.25,
        durationValue: 24,
        durationUnit: DurationUnit.months,
        compounding: CompoundingFrequency.quarterly,
      );

      final ScheduleValuation after1Year =
          ScheduleCalculator.evaluateFixedDeposit(
            principal: 500000,
            schedule: schedule,
            asOf: DateTime.utc(2026, 12, 9),
          );
      expect(after1Year.hasError, isFalse);
      expect(after1Year.isCompleted, isFalse);
      expect(after1Year.currentValue, closeTo(537248.1, 1.0));
      expect(after1Year.interestOrGain, closeTo(37248.1, 1.0));
      expect(after1Year.maturityOrPayoffDate, '2027-12-09');
      expect(after1Year.progress, closeTo(0.5, 0.01));

      final ScheduleValuation pastMaturity =
          ScheduleCalculator.evaluateFixedDeposit(
            principal: 500000,
            schedule: schedule,
            asOf: DateTime.utc(2030, 6, 1),
          );
      expect(pastMaturity.isCompleted, isTrue);
      expect(pastMaturity.progress, 1.0);
      expect(
        pastMaturity.currentValue,
        closeTo(pastMaturity.maturityValue!, 0.01),
      );
      expect(pastMaturity.currentValue, closeTo(577270.0, 2.0));
    });

    test('supports simple interest and future start dates', () {
      const HoldingSchedule schedule = HoldingSchedule(
        type: ScheduleType.fixedDeposit,
        startDate: '2026-01-01',
        annualRatePercent: 8.0,
        durationValue: 1,
        durationUnit: DurationUnit.years,
        compounding: CompoundingFrequency.simple,
      );

      final ScheduleValuation upcoming =
          ScheduleCalculator.evaluateFixedDeposit(
            principal: 100000,
            schedule: schedule,
            asOf: DateTime.utc(2025, 12, 15),
          );
      expect(upcoming.isUpcoming, isTrue);
      expect(upcoming.currentValue, 100000);
      expect(upcoming.interestOrGain, 0);

      final ScheduleValuation matured = ScheduleCalculator.evaluateFixedDeposit(
        principal: 100000,
        schedule: schedule,
        asOf: DateTime.utc(2027, 1, 1),
      );
      expect(matured.isCompleted, isTrue);
      expect(matured.currentValue, closeTo(108000, 0.5));
    });
  });

  group('ScheduleCalculator - Recurring Deposit (RD)', () {
    test('accumulates monthly installments with quarterly compounding', () {
      const HoldingSchedule schedule = HoldingSchedule(
        type: ScheduleType.recurringDeposit,
        startDate: '2025-10-01',
        frequency: ScheduleFrequency.monthly,
        annualRatePercent: 6.7,
        durationValue: 36,
        durationUnit: DurationUnit.months,
        compounding: CompoundingFrequency.quarterly,
      );

      final ScheduleValuation mid = ScheduleCalculator.evaluateRecurringDeposit(
        installmentAmount: 10000,
        schedule: schedule,
        asOf: DateTime.utc(2026, 12, 9),
      );
      expect(mid.completedCount, 15);
      expect(mid.totalCount, 36);
      expect(mid.principalOrInvested, 150000);
      expect(mid.interestOrGain, greaterThan(5500));
      expect(mid.currentValue, closeTo(156204, 50));
      expect(mid.isCompleted, isFalse);

      final ScheduleValuation matured =
          ScheduleCalculator.evaluateRecurringDeposit(
            installmentAmount: 10000,
            schedule: schedule,
            asOf: DateTime.utc(2030, 1, 1),
          );
      expect(matured.isCompleted, isTrue);
      expect(matured.completedCount, 36);
      expect(matured.principalOrInvested, 360000);
      expect(matured.currentValue, closeTo(matured.maturityValue!, 0.01));
      expect(matured.currentValue, greaterThan(395000));
    });
  });

  group('ScheduleCalculator - Market SIP historical valuation', () {
    test('computes distinct market value vs invested cash using historical cycle prices', () {
      // Invest ₹10,000/month over 3 cycles at different prices:
      // Apr 5 @ 100 -> 100 units
      // May 5 @ 125 -> 80 units
      // Jun 5 @ 200 -> 50 units
      // Total invested = ₹30,000; Total SIP units = 230 units.
      final HoldingSchedule baseSchedule = const HoldingSchedule(
        type: ScheduleType.sip,
        startDate: '2026-04-05',
        frequency: ScheduleFrequency.monthly,
        contributionAmount: 10000,
      );
      final Map<String, double> closes = <String, double>{
        '2026-04-06':
            100.0, // Apr 5 is Sunday -> executes next trading day Mon Apr 6
        '2026-05-05': 125.0,
        '2026-06-05': 200.0,
      };
      final List<SipLot> lots = ScheduleCalculator.resolveSipLotsFromCloses(
        schedule: baseSchedule,
        dailyClosesByIsoDate: closes,
        asOf: DateTime.utc(2026, 6, 20),
      );
      expect(lots, hasLength(3));
      expect(lots[0].priceDate, '2026-04-06');
      expect(lots[0].units, closeTo(100.0, 1e-6));
      expect(lots[1].units, closeTo(80.0, 1e-6));
      expect(lots[2].units, closeTo(50.0, 1e-6));

      final HoldingSchedule pricedSchedule = baseSchedule.copyWith(
        sipLots: lots,
      );

      // At current price ₹150:
      // SIP market value = 230 * 150 = ₹34,500 (vs ₹30,000 invested -> +₹4,500 / +15%).
      final ScheduleValuation gainEval = ScheduleCalculator.evaluateSip(
        baseUnits: 50, // existing 50 units worth ₹7,500
        currentPrice: 150.0,
        schedule: pricedSchedule,
        asOf: DateTime.utc(2026, 6, 20),
      );
      expect(gainEval.principalOrInvested, closeTo(30000, 0.01));
      expect(gainEval.sipUnits, closeTo(230.0, 1e-6));
      expect(gainEval.totalUnits, closeTo(280.0, 1e-6));
      expect(gainEval.sipMarketValue, closeTo(34500.0, 0.01));
      expect(gainEval.currentValue, closeTo(42000.0, 0.01));
      expect(gainEval.interestOrGain, closeTo(4500.0, 0.01));
      expect(gainEval.gainPercent, closeTo(15.0, 0.01));
      expect(gainEval.averageBuyPrice, closeTo(30000 / 230, 0.01));
      expect(gainEval.usesHistoricalSipPricing, isTrue);
      expect(gainEval.estimatedCycleCount, 0);

      // When current price falls to ₹100:
      // SIP market value = 230 * 100 = ₹23,000 (vs ₹30,000 invested -> -₹7,000 / -23.33%).
      final ScheduleValuation lossEval = ScheduleCalculator.evaluateSip(
        baseUnits: 0,
        currentPrice: 100.0,
        schedule: pricedSchedule,
        asOf: DateTime.utc(2026, 6, 20),
      );
      expect(lossEval.sipMarketValue, closeTo(23000.0, 0.01));
      expect(lossEval.currentValue, closeTo(23000.0, 0.01));
      expect(lossEval.interestOrGain, closeTo(-7000.0, 0.01));
      expect(lossEval.gainPercent, closeTo(-23.33, 0.05));
    });

    test('reconciledDate excludes already absorbed past cycles', () {
      const HoldingSchedule schedule = HoldingSchedule(
        type: ScheduleType.sip,
        startDate: '2026-01-05',
        frequency: ScheduleFrequency.monthly,
        contributionAmount: 5000,
        reconciledDate: '2026-03-10',
      );
      final List<String> due = ScheduleCalculator.dueSipCycleDates(
        schedule,
        asOf: DateTime.utc(2026, 5, 20),
      );
      expect(due, <String>['2026-04-05', '2026-05-05']);
    });

    test('AssetRepository fetches Yahoo historical daily closes, persists SIP lots, and reconciles units', () async {
      final int apr6 =
          DateTime.utc(2026, 4, 6, 10).millisecondsSinceEpoch ~/ 1000;
      final int may5 =
          DateTime.utc(2026, 5, 5, 10).millisecondsSinceEpoch ~/ 1000;
      final int jun5 =
          DateTime.utc(2026, 6, 5, 10).millisecondsSinceEpoch ~/ 1000;

      final MockClient client = MockClient((http.Request request) async {
        expect(request.url.path, contains('NIFTYBEES.NS'));
        return http.Response(
          jsonEncode(<String, Object?>{
            'chart': <String, Object?>{
              'result': <Object?>[
                <String, Object?>{
                  'meta': <String, Object?>{
                    'currency': 'INR',
                    'symbol': 'NIFTYBEES.NS',
                    'shortName': 'Nifty 50 BeES',
                    'regularMarketPrice': 280.0,
                  },
                  'timestamp': <int>[apr6, may5, jun5],
                  'indicators': <String, Object?>{
                    'quote': <Object?>[
                      <String, Object?>{
                        'close': <double>[200.0, 250.0, 260.0],
                      },
                    ],
                  },
                },
              ],
              'error': null,
            },
          }),
          200,
        );
      });

      final StockPriceService priceService = StockPriceService(
        StockApi(client: client),
      );
      final _InMemoryAssetDao dao = _InMemoryAssetDao(<AssetEntity>[
        AssetEntity(
          id: 11,
          portfolioId: 1,
          type: AssetType.mutualFund,
          name: 'Nifty 50 BeES',
          currency: 'INR',
          symbol: 'NIFTYBEES.NS',
          quantity: 0,
          lastPrice: 280.0,
          schedule: const HoldingSchedule(
            type: ScheduleType.sip,
            startDate: '2026-04-05',
            frequency: ScheduleFrequency.monthly,
            contributionAmount: 10000,
          ),
          createdAt: 1,
          updatedAt: 1,
        ),
      ]);
      final AssetRepository repo = AssetRepository(
        dao,
        priceService,
        fxRepositoryForTest(),
      );

      final Result<SipPriceResolution> res = await repo.resolveSipSchedule(
        symbol: 'NIFTYBEES.NS',
        currency: 'INR',
        schedule: dao.assets.first.schedule!,
        asOf: DateTime.utc(2026, 6, 15),
      );
      expect(res.isSuccess, isTrue);
      final HoldingSchedule resolved = res.value.schedule;
      expect(resolved.sipLots, hasLength(3));
      // Units: 10000/200 (50) + 10000/250 (40) + 10000/260 (38.4615) = 128.4615
      final AssetEntity updatedAsset = dao.assets.first.copyWith(
        schedule: resolved,
        lastPrice: res.value.latestPrice,
      );
      final ScheduleValuation val = updatedAsset.evaluateSchedule(
        asOf: DateTime.utc(2026, 6, 15),
      )!;
      expect(val.principalOrInvested, closeTo(30000, 0.01));
      expect(val.sipUnits, closeTo(50 + 40 + (10000 / 260), 1e-4));
      // Market value at ₹280/unit = 128.4615 * 280 = ₹35,969.23 != ₹30,000!
      expect(val.currentValue, closeTo((50 + 40 + (10000 / 260)) * 280, 0.5));
      expect(val.interestOrGain, greaterThan(5900));

      // Reconcile actual units from broker statement:
      final AssetEntity reconciled = await repo.reconcileSipUnits(
        updatedAsset,
        129.5,
        asOf: DateTime.utc(2026, 6, 15),
      );
      expect(reconciled.quantity, 129.5);
      expect(reconciled.schedule?.reconciledDate, '2026-06-15');
      expect(reconciled.schedule?.sipLots, isEmpty);
    });
  });

  group('ScheduleCalculator - Loan & Mortgage EMI', () {
    test(
      'solves implied annual rate and amortizes balance over elapsed months',
      () {
        const HoldingSchedule schedule = HoldingSchedule(
          type: ScheduleType.loanEmi,
          startDate: '2026-06-05',
          loanInputMode: LoanInputMode.emi,
          emiAmount: 34500,
          durationValue: 144,
          durationUnit: DurationUnit.months,
        );

        final ScheduleValuation after6m = ScheduleCalculator.evaluateLoanEmi(
          principal: 3200000,
          schedule: schedule,
          asOf: DateTime.utc(2026, 12, 9),
        );
        expect(after6m.hasError, isFalse);
        expect(after6m.annualRatePercent, closeTo(7.92, 0.05));
        expect(after6m.completedCount, 6);
        expect(after6m.remainingCount, 138);
        expect(after6m.principalPaid, closeTo(81600, 150));
        expect(after6m.currentValue, closeTo(3118400, 150));
        expect(after6m.isCompleted, isFalse);

        // Verify rate-first mode produces the same EMI and paydown.
        final HoldingSchedule rateSchedule = HoldingSchedule(
          type: ScheduleType.loanEmi,
          startDate: '2026-06-05',
          loanInputMode: LoanInputMode.rate,
          annualRatePercent: after6m.annualRatePercent,
          durationValue: 144,
          durationUnit: DurationUnit.months,
        );
        final ScheduleValuation fromRate = ScheduleCalculator.evaluateLoanEmi(
          principal: 3200000,
          schedule: rateSchedule,
          asOf: DateTime.utc(2026, 12, 9),
        );
        expect(fromRate.monthlyEmi, closeTo(34500, 15));
        expect(fromRate.currentValue, closeTo(after6m.currentValue, 150));

        // Verify paid off once full tenure elapses.
        final ScheduleValuation paidOff = ScheduleCalculator.evaluateLoanEmi(
          principal: 3200000,
          schedule: schedule,
          asOf: DateTime.utc(2039, 1, 1),
        );
        expect(paidOff.isCompleted, isTrue);
        expect(paidOff.currentValue, 0.0);
        expect(paidOff.remainingCount, 0);
      },
    );

    test(
      'rejects under-paying EMI and blocks LiabilityFormState validation',
      () {
        const LiabilityFormState badForm = LiabilityFormState(
          portfolioId: 1,
          type: LiabilityType.loan,
          name: 'Underpaying test',
          currency: 'INR',
          amount: '1000000',
          schedule: HoldingSchedule(
            type: ScheduleType.loanEmi,
            startDate: '2026-06-05',
            loanInputMode: LoanInputMode.emi,
            emiAmount: 5000,
            durationValue: 60,
            durationUnit: DurationUnit.months,
          ),
          loading: false,
        );
        expect(badForm.validate(), isNotNull);
        expect(badForm.validate(), contains('EMI'));
      },
    );
  });

  group('Persistence, NetWorthCalculator, & Backup serialization', () {
    test(
      'AppDatabase migrates schema v6 to v7 adding scheduleJson columns',
      () async {
        final _MigrationFakeDb db = _MigrationFakeDb(version: 6);
        await AppDatabase.prepareOpen(db);
        expect(db.version, AppDatabase.schemaVersion);
        expect(
          db.executed,
          contains('ALTER TABLE assets ADD COLUMN scheduleJson TEXT'),
        );
        expect(
          db.executed,
          contains('ALTER TABLE liabilities ADD COLUMN scheduleJson TEXT'),
        );
      },
    );

    test('Backup round-trips schedules and omits key on manual holdings', () {
      final AssetEntity sipAsset = AssetEntity(
        id: 1,
        portfolioId: 1,
        type: AssetType.stock,
        name: 'Apple Inc.',
        currency: 'USD',
        symbol: 'AAPL',
        quantity: 10,
        lastPrice: 220,
        schedule: const HoldingSchedule(
          type: ScheduleType.sip,
          startDate: '2026-01-05',
          frequency: ScheduleFrequency.monthly,
          contributionAmount: 250,
          sipLots: <SipLot>[
            SipLot(
              date: '2026-01-05',
              investedAmount: 250,
              executionPrice: 200,
              units: 1.25,
              priceDate: '2026-01-05',
            ),
          ],
        ),
        createdAt: 1,
        updatedAt: 1,
      );
      final AssetEntity manualAsset = AssetEntity(
        id: 2,
        portfolioId: 1,
        type: AssetType.bankDeposit,
        name: 'Manual savings',
        currency: 'USD',
        manualValue: 5000,
        createdAt: 1,
        updatedAt: 1,
      );
      final LiabilityEntity emiLoan = LiabilityEntity(
        id: 3,
        portfolioId: 1,
        type: LiabilityType.loan,
        name: 'Car loan',
        currency: 'USD',
        amount: 20000,
        schedule: const HoldingSchedule(
          type: ScheduleType.loanEmi,
          startDate: '2026-01-05',
          emiAmount: 650,
          durationValue: 36,
          durationUnit: DurationUnit.months,
        ),
        createdAt: 1,
        updatedAt: 1,
      );

      final Map<String, Object?> manualJson = assetToBackup(manualAsset)
          .toJson();
      expect(manualJson.containsKey('schedule'), isFalse);

      final BackupAsset restoredSipBackup = BackupAsset.fromJson(
        jsonDecode(jsonEncode(assetToBackup(sipAsset).toJson()))
            as Map<String, Object?>,
      );
      final AssetEntity restoredSip = backupToAsset(restoredSipBackup, 1, 99);
      expect(restoredSip.schedule, sipAsset.schedule);

      final BackupLiability restoredLoanBackup = BackupLiability.fromJson(
        jsonDecode(jsonEncode(liabilityToBackup(emiLoan).toJson()))
            as Map<String, Object?>,
      );
      final LiabilityEntity restoredLoan = backupToLiability(
        restoredLoanBackup,
        1,
        99,
      );
      expect(restoredLoan.schedule, emiLoan.schedule);
    });

    test('AssetFormState allows zero opening quantity when SIP is active', () {
      const AssetFormState sipForm = AssetFormState(
        portfolioId: 1,
        type: AssetType.mutualFund,
        symbol: 'NIFTYBEES',
        currency: 'INR',
        quantity: '0',
        schedule: HoldingSchedule(
          type: ScheduleType.sip,
          startDate: '2026-05-05',
          contributionAmount: 10000,
        ),
        loading: false,
      );
      expect(sipForm.validate(), isNull);
    });

    test('NetWorthCalculator incorporates accrued FD and reduced Loan EMI', () {
      final AssetEntity fd = AssetEntity(
        id: 1,
        portfolioId: 1,
        type: AssetType.bankDeposit,
        name: 'Term FD',
        currency: 'INR',
        manualValue: 100000,
        schedule: const HoldingSchedule(
          type: ScheduleType.fixedDeposit,
          startDate: '2020-01-01',
          annualRatePercent: 8.0,
          durationValue: 12,
          durationUnit: DurationUnit.months,
          compounding: CompoundingFrequency.simple,
        ),
        createdAt: 1,
        updatedAt: 1,
      );
      final LiabilityEntity loan = LiabilityEntity(
        id: 2,
        portfolioId: 1,
        type: LiabilityType.loan,
        name: 'Old loan',
        currency: 'INR',
        amount: 50000,
        schedule: const HoldingSchedule(
          type: ScheduleType.loanEmi,
          startDate: '2020-01-01',
          emiAmount: 5000,
          durationValue: 12,
          durationUnit: DurationUnit.months,
        ),
        createdAt: 1,
        updatedAt: 1,
      );
      final summary = const NetWorthCalculator().calculate(
        assets: <AssetEntity>[fd],
        liabilities: <LiabilityEntity>[loan],
        baseCurrency: 'INR',
        converter: const CurrencyConverter.empty(),
      );
      expect(summary.totalAssets, closeTo(108000, 100));
      expect(summary.totalLiabilities, 0.0);
    });
  });

  group('UI Widgets - Builder Sheet, Home Subtitles, & Holding Glance', () {
    testWidgets(
      'ScheduleBuilderScreen configures FD and returns ScheduleBuilderResult',
      (WidgetTester tester) async {
        ScheduleBuilderResult? captured;
        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (BuildContext context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      captured = await showScheduleBuilderSheet(
                        context,
                        isAsset: true,
                        assetType: AssetType.bankDeposit,
                        currency: 'INR',
                        baseAmountText: '500000',
                      );
                    },
                    child: const Text('Open Builder'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Builder'));
        await tester.pumpAndSettle();

        expect(find.text('Deposit schedule'), findsOneWidget);
        expect(find.text('Fixed deposit (FD)'), findsOneWidget);
        expect(find.text('Recurring (RD)'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey<String>('apply-schedule-button')),
        );
        await tester.pumpAndSettle();

        expect(captured, isNotNull);
        expect(captured!.removed, isFalse);
        expect(captured!.schedule?.type, ScheduleType.fixedDeposit);
        expect(captured!.updatedAmountText, '500000');
      },
    );

    testWidgets(
      'ScheduleBuilderScreen for Loan EMI toggles rate mode and blocks under-paying EMI',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          _wrapApp(
            const ScheduleBuilderScreen(
              isAsset: false,
              liabilityType: LiabilityType.loan,
              currency: 'INR',
              baseAmountText: '1000000',
              initialSchedule: HoldingSchedule(
                type: ScheduleType.loanEmi,
                startDate: '2026-06-05',
                loanInputMode: LoanInputMode.emi,
                emiAmount: 5000,
                durationValue: 60,
                durationUnit: DurationUnit.months,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Loan EMI schedule'), findsOneWidget);
        final FilledButton applyBtn = tester.widget<FilledButton>(
          find.byKey(const ValueKey<String>('apply-schedule-button')),
        );
        expect(applyBtn.onPressed, isNull);

        await tester.ensureVisible(
          find.byKey(const ValueKey<String>('toggle-loan-input-mode')),
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('toggle-loan-input-mode')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Enter EMI instead'), findsOneWidget);
      },
    );

    testWidgets(
      'HoldingGlanceDialog shows SIP invested vs market value and Reconcile action',
      (WidgetTester tester) async {
        bool reconciledTapped = false;
        final AssetEntity sipHolding = AssetEntity(
          id: 5,
          portfolioId: 1,
          type: AssetType.mutualFund,
          name: 'Nifty 50 BeES',
          currency: 'INR',
          symbol: 'NIFTYBEES.NS',
          quantity: 100,
          lastPrice: 280.0,
          schedule: const HoldingSchedule(
            type: ScheduleType.sip,
            startDate: '2026-04-05',
            frequency: ScheduleFrequency.monthly,
            contributionAmount: 10000,
            sipLots: <SipLot>[
              SipLot(
                date: '2026-04-05',
                investedAmount: 10000,
                executionPrice: 200,
                units: 50,
                priceDate: '2026-04-06',
              ),
              SipLot(
                date: '2026-05-05',
                investedAmount: 10000,
                executionPrice: 250,
                units: 40,
                priceDate: '2026-05-05',
              ),
            ],
          ),
          createdAt: 1,
          updatedAt: 1,
        );

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: HoldingGlanceDialog(
                asset: sipHolding,
                portfolioName: 'Personal',
                hideBalances: false,
                primaryLabel: 'Edit asset',
                onPrimary: () {},
                onReconcileSip: () => reconciledTapped = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('holding-schedule-glance-card')),
          findsOneWidget,
        );
        expect(find.text('SIP invested'), findsOneWidget);
        expect(find.text('SIP market value'), findsOneWidget);
        expect(find.text('SIP gain / loss'), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const ValueKey<String>('reconcile-sip-units-button')),
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('reconcile-sip-units-button')),
        );
        expect(reconciledTapped, isTrue);
      },
    );

    test(
      'Home subtitles show calm schedule details and respect hideBalances',
      () {
        final AssetEntity fd = AssetEntity(
          id: 1,
          portfolioId: 1,
          type: AssetType.bankDeposit,
          name: 'HDFC FD',
          currency: 'INR',
          manualValue: 500000,
          schedule: const HoldingSchedule(
            type: ScheduleType.fixedDeposit,
            startDate: '2025-12-09',
            annualRatePercent: 7.25,
            durationValue: 24,
            durationUnit: DurationUnit.months,
          ),
          createdAt: 1,
          updatedAt: 1,
        );
        final String visible = assetSubtitle(
          fd,
          'INR',
          asOf: DateTime.utc(2026, 12, 9),
        );
        expect(visible, contains('FD · 7.25% p.a.'));
        expect(visible, contains('+'));

        final String hidden = assetSubtitle(
          fd,
          'INR',
          hideBalances: true,
          asOf: DateTime.utc(2026, 12, 9),
        );
        expect(hidden, 'FD · 7.25% p.a.');

        final LiabilityEntity loan = LiabilityEntity(
          id: 2,
          portfolioId: 1,
          type: LiabilityType.loan,
          name: 'Home loan',
          currency: 'INR',
          amount: 3200000,
          schedule: const HoldingSchedule(
            type: ScheduleType.loanEmi,
            startDate: '2026-06-05',
            emiAmount: 34500,
            durationValue: 144,
            durationUnit: DurationUnit.months,
          ),
          createdAt: 1,
          updatedAt: 1,
        );
        expect(
          liabilitySubtitle(loan, 'INR', asOf: DateTime.utc(2026, 12, 9)),
          contains('138 mo left'),
        );
        expect(
          liabilitySubtitle(
            loan,
            'INR',
            hideBalances: true,
            asOf: DateTime.utc(2026, 12, 9),
          ),
          'EMI · 138 mo left',
        );
      },
    );
  });
}
