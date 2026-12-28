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
import 'package:okanzo/data/remote/stock/stock_search_service.dart';
import 'package:okanzo/data/repository/asset_repository.dart';
import 'package:okanzo/data/repository/currency_converter.dart';
import 'package:okanzo/data/repository/net_worth_calculator.dart';
import 'package:okanzo/data/repository/settings_repository.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/domain/model/holding_schedule.dart';
import 'package:okanzo/domain/model/liability_type.dart';
import 'package:okanzo/l10n/app_localizations.dart';
import 'package:okanzo/ui/asset/asset_edit_view_model.dart';
import 'package:okanzo/ui/asset/asset_form_state.dart';
import 'package:okanzo/ui/components/holding_glance_dialog.dart';
import 'package:okanzo/ui/home/category_groups.dart';
import 'package:okanzo/ui/liability/liability_form_state.dart';
import 'package:okanzo/ui/schedule/correct_units_dialog.dart';
import 'package:okanzo/ui/schedule/schedule_builder_screen.dart';
import 'package:okanzo/ui/schedule/schedule_glance_card.dart';
import 'package:okanzo/ui/theme/theme.dart';
import 'package:okanzo/util/result.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
    String? expectedScheduleJson,
  }) async {
    final int idx = assets.indexWhere((AssetEntity a) => a.id == id);
    if (idx >= 0) {
      final bool applySchedule =
          scheduleJson != null &&
          (expectedScheduleJson == null ||
              assets[idx].schedule?.toJsonString() == expectedScheduleJson);
      assets[idx] = assets[idx].copyWith(
        lastPrice: price,
        lastPriceTimestamp: timestamp,
        currency: currency,
        name: name,
        schedule: applySchedule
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
    Map<int, String?> expectedSchedules = const {},
  }) async {
    for (final update in updates) {
      await updatePrice(
        update.id,
        update.price,
        update.timestamp,
        currency: update.currency,
        name: update.name,
        scheduleJson: update.scheduleJson,
        expectedScheduleJson: expectedSchedules.containsKey(update.id)
            ? expectedSchedules[update.id]
            : null,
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

http.Response _chartResponse(
  Map<String, double> closes, {
  required double latestPrice,
}) => http.Response(
  jsonEncode(<String, Object?>{
    'chart': <String, Object?>{
      'result': <Object?>[
        <String, Object?>{
          'meta': <String, Object?>{
            'currency': 'INR',
            'symbol': 'NIFTYBEES.NS',
            'regularMarketPrice': latestPrice,
          },
          'timestamp': <int>[
            for (final String date in closes.keys)
              parseIsoDate(date)!.millisecondsSinceEpoch ~/ 1000,
          ],
          'indicators': <String, Object?>{
            'quote': <Object?>[
              <String, Object?>{'close': closes.values.toList()},
            ],
          },
        },
      ],
      'error': null,
    },
  }),
  200,
);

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

    test('matures at the bank figure whether or not leap days fall inside', () {
      double maturityOf(String start, int months) =>
          ScheduleCalculator.evaluateFixedDeposit(
            principal: 500000,
            schedule: HoldingSchedule(
              type: ScheduleType.fixedDeposit,
              startDate: start,
              annualRatePercent: 7.25,
              durationValue: months,
            ),
            asOf: DateTime.utc(2050, 1, 1),
          ).currentValue;

      // 500,000 x (1 + 0.0725 / 4)^8, with and without 29 Feb 2024.
      expect(maturityOf('2023-06-15', 24), closeTo(577269.77, 0.01));
      expect(maturityOf('2021-06-15', 24), closeTo(577269.77, 0.01));
      expect(maturityOf('2024-02-29', 12), closeTo(537247.51, 0.01));
      expect(maturityOf('2023-06-15', 120), closeTo(1025685.16, 0.01));
    });

    test('adds the elapsed share of the current month to whole months', () {
      // 120,000 at 10% simple interest earns exactly 1,000 each month.
      double interestOn(String start, DateTime day) =>
          ScheduleCalculator.evaluateFixedDeposit(
            principal: 120000,
            schedule: HoldingSchedule(
              type: ScheduleType.fixedDeposit,
              startDate: start,
              annualRatePercent: 10,
              compounding: CompoundingFrequency.simple,
            ),
            asOf: day,
          ).interestOrGain;

      // From 31 Jan the first month ends on 28 Feb and the second on 31 Mar.
      expect(
        interestOn('2026-01-31', DateTime.utc(2026, 2, 14)),
        closeTo(500, 1e-6),
      );
      expect(
        interestOn('2026-01-31', DateTime.utc(2026, 2, 28)),
        closeTo(1000, 1e-6),
      );
      expect(
        interestOn('2026-01-31', DateTime.utc(2026, 3, 1)),
        closeTo(1032.258065, 1e-6),
      );
      expect(
        interestOn('2026-01-31', DateTime.utc(2026, 3, 31)),
        closeTo(2000, 1e-6),
      );
      expect(
        interestOn('2028-01-31', DateTime.utc(2028, 2, 29)),
        closeTo(1000, 1e-6),
      );
      expect(
        interestOn('2023-06-15', DateTime.utc(2027, 6, 15)),
        closeTo(48000, 1e-6),
      );
    });
  });

  test('every schedule with a fixed length knows the day it ends', () {
    final DateTime day = DateTime.utc(2026, 8, 1);
    String? endOf(ScheduleType type, String start, int? months) {
      final HoldingSchedule schedule = HoldingSchedule(
        type: type,
        startDate: start,
        annualRatePercent: 7,
        durationValue: months,
        contributionAmount: 15000,
        emiAmount: 34500,
      );
      return switch (type) {
        ScheduleType.fixedDeposit => ScheduleCalculator.evaluateFixedDeposit(
          principal: 500000,
          schedule: schedule,
          asOf: day,
        ),
        ScheduleType.recurringDeposit =>
          ScheduleCalculator.evaluateRecurringDeposit(
            installmentAmount: 10000,
            schedule: schedule,
            asOf: day,
          ),
        ScheduleType.sip => ScheduleCalculator.evaluateSip(
          baseUnits: 0,
          currentPrice: 280,
          schedule: schedule,
          asOf: day,
        ),
        ScheduleType.loanEmi => ScheduleCalculator.evaluateLoanEmi(
          principal: 3200000,
          schedule: schedule,
          asOf: day,
        ),
      }.endDate;
    }

    expect(endOf(ScheduleType.fixedDeposit, '2025-12-09', 24), '2027-12-09');
    expect(
      endOf(ScheduleType.recurringDeposit, '2026-01-31', 13),
      '2027-02-28',
    );
    expect(endOf(ScheduleType.loanEmi, '2026-06-05', 144), '2038-06-05');
    // A SIP ends with its 36th installment, not one interval after it.
    expect(endOf(ScheduleType.sip, '2026-04-05', 36), '2029-03-05');
    expect(endOf(ScheduleType.fixedDeposit, '2025-12-09', null), isNull);
    expect(endOf(ScheduleType.sip, '2026-04-05', null), isNull);
  });

  group('ScheduleCalculator - curve', () {
    test('a Fixed Deposit curve is sampled evenly, and only on request', () {
      const HoldingSchedule schedule = HoldingSchedule(
        type: ScheduleType.fixedDeposit,
        startDate: '2023-06-15',
        annualRatePercent: 7.25,
        durationValue: 24,
      );
      final DateTime halfway = DateTime.utc(2024, 6, 15);
      expect(
        ScheduleCalculator.evaluateFixedDeposit(
          principal: 500000,
          schedule: schedule,
          asOf: halfway,
        ).curvePoints,
        isEmpty,
      );

      final ScheduleValuation valuation =
          ScheduleCalculator.evaluateFixedDeposit(
            principal: 500000,
            schedule: schedule,
            asOf: halfway,
            includeCurve: true,
          );
      final List<CurvePoint> curve = valuation.curvePoints;
      expect(curve, hasLength(25));
      expect((curve.first.fraction, curve.first.value), (0.0, 500000.0));
      expect(curve.last.fraction, 1.0);
      expect(curve.last.value, closeTo(577269.77, 0.01));
      // Today is exactly halfway, so its marker sits on the middle sample.
      expect(curve[12].fraction, valuation.todayFraction);
      expect(curve[12].value, closeTo(valuation.currentValue, 1e-6));
    });

    test('a loan curve falls from the principal to zero, only on request', () {
      ScheduleValuation evaluate(
        double principal,
        int months, {
        bool includeCurve = true,
      }) => ScheduleCalculator.evaluateLoanEmi(
        principal: principal,
        schedule: HoldingSchedule(
          type: ScheduleType.loanEmi,
          startDate: '2026-01-31',
          loanInputMode: LoanInputMode.rate,
          annualRatePercent: 0,
          durationValue: months,
        ),
        asOf: DateTime.utc(2026, 3, 31),
        includeCurve: includeCurve,
      );
      expect(evaluate(24000, 24, includeCurve: false).curvePoints, isEmpty);

      // Without interest every month repays the same amount.
      final List<CurvePoint> twoYears = evaluate(24000, 24).curvePoints;
      expect(twoYears, hasLength(25));
      for (int i = 0; i <= 24; i++) {
        expect(twoYears[i].fraction, closeTo(i / 24, 1e-9));
        expect(twoYears[i].value, closeTo(24000 - 1000.0 * i, 1e-6));
      }
      expect(evaluate(3200000, 144).curvePoints, hasLength(25));
      // A short loan has no more balances than months.
      expect(evaluate(6000, 6).curvePoints, hasLength(7));
    });

    test(
      'a Recurring Deposit curve rises evenly to maturity, only on request',
      () {
        ScheduleValuation evaluate(
          int? months, {
          double rate = 0,
          bool includeCurve = true,
        }) => ScheduleCalculator.evaluateRecurringDeposit(
          installmentAmount: 1000,
          schedule: HoldingSchedule(
            type: ScheduleType.recurringDeposit,
            startDate: '2024-01-31',
            annualRatePercent: rate,
            durationValue: months,
          ),
          asOf: DateTime.utc(2024, 7, 31),
          includeCurve: includeCurve,
        );
        expect(evaluate(12, includeCurve: false).curvePoints, isEmpty);

        // Each sample is taken just before that day's 1,000 is paid in.
        final List<CurvePoint> oneYear = evaluate(12).curvePoints;
        expect(oneYear, hasLength(13));
        for (int i = 0; i <= 12; i++) {
          expect(oneYear[i].fraction, closeTo(i / 12, 1e-9));
          expect(oneYear[i].value, closeTo(1000.0 * i, 1e-6));
        }
        expect(evaluate(12).todayFraction, closeTo(0.5, 1e-9));

        final ScheduleValuation tenYears = evaluate(120, rate: 6.7);
        expect(tenYears.curvePoints.length, inInclusiveRange(20, 26));
        expect(tenYears.curvePoints.last.fraction, 1.0);
        expect(
          tenYears.curvePoints.last.value,
          closeTo(tenYears.maturityValue!, 1e-6),
        );
        // Without a duration the curve looks one year of installments ahead.
        expect(evaluate(null).curvePoints.last.value, closeTo(12000, 1e-6));
        expect(evaluate(null).todayFraction, closeTo(0.5, 1e-9));
      },
    );

    test('a SIP curve has one point per counted installment', () {
      SipLot lot(String date, double price) => SipLot(
        date: date,
        investedAmount: 10000,
        executionPrice: price,
        units: 10000 / price,
        priceDate: date,
      );
      ScheduleValuation evaluate(
        DateTime day, {
        double? price = 150,
        bool includeCurve = true,
      }) => ScheduleCalculator.evaluateSip(
        baseUnits: 50,
        currentPrice: price,
        schedule: HoldingSchedule(
          type: ScheduleType.sip,
          startDate: '2026-04-06',
          contributionAmount: 10000,
          sipLots: <SipLot>[
            lot('2026-04-06', 100),
            lot('2026-05-06', 125),
            lot('2026-06-06', 200),
          ],
        ),
        asOf: day,
        includeCurve: includeCurve,
      );
      final DateTime june = DateTime.utc(2026, 6, 20);
      expect(evaluate(june, includeCurve: false).curvePoints, isEmpty);

      // 50 units, then 100, 80 and 50 more, all worth 150 each today.
      final ScheduleValuation valuation = evaluate(june);
      expect(
        <(double, double)>[
          for (final CurvePoint point in valuation.curvePoints)
            (point.fraction, point.value),
        ],
        <(double, double)>[(0.0, 22500.0), (0.5, 34500.0), (1.0, 42000.0)],
      );
      expect(valuation.todayFraction, 1.0);
      expect(evaluate(DateTime.utc(2026, 4, 20)).curvePoints, isEmpty);
      expect(evaluate(june, price: null).curvePoints, isEmpty);
    });
  });

  test('an open-ended deposit looks one year ahead of today', () {
    ScheduleValuation at(DateTime day) =>
        ScheduleCalculator.evaluateFixedDeposit(
          principal: 500000,
          schedule: const HoldingSchedule(
            type: ScheduleType.fixedDeposit,
            startDate: '2023-12-28',
            annualRatePercent: 7.25,
          ),
          asOf: day,
          includeCurve: true,
        );
    final ScheduleValuation afterThreeYears = at(DateTime.utc(2026, 12, 28));

    expect(
      afterThreeYears.maturityValue,
      closeTo(at(DateTime.utc(2027, 12, 28)).currentValue, 1e-6),
    );
    expect(
      afterThreeYears.curvePoints.last.value,
      afterThreeYears.maturityValue,
    );
    expect(afterThreeYears.todayFraction, closeTo(36 / 48, 1e-9));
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

    test('every installment earns the bank interest up to maturity', () {
      double maturityOf(
        double installment,
        String start,
        int months, {
        required double rate,
        ScheduleFrequency frequency = ScheduleFrequency.monthly,
        CompoundingFrequency compounding = CompoundingFrequency.quarterly,
      }) => ScheduleCalculator.evaluateRecurringDeposit(
        installmentAmount: installment,
        schedule: HoldingSchedule(
          type: ScheduleType.recurringDeposit,
          startDate: start,
          frequency: frequency,
          annualRatePercent: rate,
          durationValue: months,
          compounding: compounding,
        ),
        asOf: DateTime.utc(2050, 1, 1),
      ).currentValue;

      // Sum of 10,000 x (1 + 0.067 / 4)^(4 x months left / 12) per installment,
      // the same with a leap day inside and from a month-end start.
      expect(
        maturityOf(10000, '2025-10-01', 36, rate: 6.7),
        closeTo(399492.08, 0.01),
      );
      expect(
        maturityOf(10000, '2023-06-15', 24, rate: 6.7),
        closeTo(257388.59, 0.01),
      );
      expect(
        maturityOf(10000, '2024-01-31', 12, rate: 6.7),
        closeTo(124420.32, 0.01),
      );
      expect(
        maturityOf(
          30000,
          '2023-11-30',
          24,
          rate: 7,
          frequency: ScheduleFrequency.quarterly,
        ),
        closeTo(259692.37, 0.01),
      );
      // 25 of simple interest for each of 12 + 11 + ... + 1 months.
      expect(
        maturityOf(
          5000,
          '2023-06-15',
          12,
          rate: 6,
          compounding: CompoundingFrequency.simple,
        ),
        closeTo(61950, 0.01),
      );
      expect(
        maturityOf(10000, '2024-01-31', 12, rate: 0),
        closeTo(120000, 1e-6),
      );
    });

    test('month-end installments are measured from the start date', () {
      // 12,000 at 10% simple interest earns exactly 100 each month. By 30 Apr
      // the installments of 31 Jan, 28 Feb and 31 Mar have earned 3, 2 and 1.
      final ScheduleValuation april =
          ScheduleCalculator.evaluateRecurringDeposit(
            installmentAmount: 12000,
            schedule: const HoldingSchedule(
              type: ScheduleType.recurringDeposit,
              startDate: '2026-01-31',
              annualRatePercent: 10,
              durationValue: 12,
              compounding: CompoundingFrequency.simple,
            ),
            asOf: DateTime.utc(2026, 4, 30),
          );
      expect(april.completedCount, 4);
      expect(april.interestOrGain, closeTo(600, 1e-6));
      expect(april.currentValue, closeTo(48600, 1e-6));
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

    test('a recorded installment keeps its own amount and units', () {
      const HoldingSchedule raised = HoldingSchedule(
        type: ScheduleType.sip,
        startDate: '2026-01-05',
        contributionAmount: 20000,
        sipLots: <SipLot>[
          SipLot(
            date: '2026-01-05',
            investedAmount: 15000,
            executionPrice: 100,
            units: 150,
            priceDate: '2026-01-05',
          ),
          SipLot(
            date: '2026-02-05',
            investedAmount: 15000,
            executionPrice: 120,
            units: 125,
            isHistorical: false,
          ),
        ],
      );
      // The March installment has no record, so it is 20,000 at today's price.
      final ScheduleValuation march = ScheduleCalculator.evaluateSip(
        baseUnits: 0,
        currentPrice: 200,
        schedule: raised,
        asOf: DateTime.utc(2026, 3, 20),
      );
      expect(march.completedCount, 3);
      expect(march.principalOrInvested, closeTo(50000, 1e-6));
      expect(march.sipUnits, closeTo(375, 1e-6));
      expect(march.currentValue, closeTo(75000, 1e-6));
      expect(march.historicalCycleCount, 1);
      expect(march.estimatedCycleCount, 2);
    });

    test(
      'closing prices replace a provisional price, never the amount paid',
      () {
        const SipLot january = SipLot(
          date: '2026-01-05',
          investedAmount: 15000,
          executionPrice: 100,
          units: 150,
          priceDate: '2026-01-05',
        );
        final List<SipLot> lots = ScheduleCalculator.resolveSipLotsFromCloses(
          schedule: const HoldingSchedule(
            type: ScheduleType.sip,
            startDate: '2026-01-05',
            contributionAmount: 20000,
            sipLots: <SipLot>[
              january,
              SipLot(
                date: '2026-02-05',
                investedAmount: 15000,
                executionPrice: 120,
                units: 125,
                isHistorical: false,
              ),
            ],
          ),
          dailyClosesByIsoDate: const <String, double>{
            '2026-01-05': 101,
            '2026-02-05': 125,
            '2026-03-05': 160,
          },
          asOf: DateTime.utc(2026, 3, 20),
        );
        expect(lots, <SipLot>[
          january,
          const SipLot(
            date: '2026-02-05',
            investedAmount: 15000,
            executionPrice: 125,
            units: 120,
            priceDate: '2026-02-05',
          ),
          const SipLot(
            date: '2026-03-05',
            investedAmount: 20000,
            executionPrice: 160,
            units: 125,
            priceDate: '2026-03-05',
          ),
        ]);
      },
    );

    test(
      'a provisional record survives a refresh that finds no closing price',
      () {
        const SipLot provisional = SipLot(
          date: '2026-01-05',
          investedAmount: 15000,
          executionPrice: 120,
          units: 125,
          isHistorical: false,
        );
        List<SipLot> refresh({double? latestPrice}) =>
            ScheduleCalculator.resolveSipLotsFromCloses(
              schedule: const HoldingSchedule(
                type: ScheduleType.sip,
                startDate: '2026-01-05',
                contributionAmount: 20000,
                sipLots: <SipLot>[provisional],
              ),
              dailyClosesByIsoDate: const <String, double>{},
              fallbackCurrentPrice: latestPrice,
              asOf: DateTime.utc(2026, 1, 20),
            );
        expect(refresh(), <SipLot>[provisional]);
        expect(refresh(latestPrice: 150), const <SipLot>[
          SipLot(
            date: '2026-01-05',
            investedAmount: 15000,
            executionPrice: 150,
            units: 100,
            isHistorical: false,
          ),
        ]);
      },
    );

    test('raising a SIP changes future installments only, twice in a row', () {
      const SipLot january = SipLot(
        date: '2026-01-05',
        investedAmount: 15000,
        executionPrice: 100,
        units: 150,
        priceDate: '2026-01-05',
      );
      double investedBy(HoldingSchedule schedule, DateTime day) =>
          ScheduleCalculator.evaluateSip(
            baseUnits: 0,
            currentPrice: 200,
            schedule: schedule,
            asOf: day,
          ).principalOrInvested;
      const HoldingSchedule original = HoldingSchedule(
        type: ScheduleType.sip,
        startDate: '2026-01-05',
        contributionAmount: 15000,
        sipLots: <SipLot>[january],
      );

      final HoldingSchedule raised = ScheduleCalculator.raiseSipAmount(
        original,
        20000,
        latestPrice: 125,
        asOf: DateTime.utc(2026, 3, 5),
      );
      expect(
        raised,
        original.copyWith(
          contributionAmount: 20000,
          sipLots: const <SipLot>[
            january,
            SipLot(
              date: '2026-02-05',
              investedAmount: 15000,
              executionPrice: 125,
              units: 120,
              isHistorical: false,
            ),
            // Due on the very day of the change, so already paid at 15,000.
            SipLot(
              date: '2026-03-05',
              investedAmount: 15000,
              executionPrice: 125,
              units: 120,
              isHistorical: false,
            ),
          ],
        ),
      );
      expect(investedBy(raised, DateTime.utc(2026, 3, 5)), 45000);
      expect(investedBy(raised, DateTime.utc(2026, 5, 20)), 85000);

      final HoldingSchedule raisedAgain = ScheduleCalculator.raiseSipAmount(
        raised,
        25000,
        latestPrice: 160,
        asOf: DateTime.utc(2026, 5, 20),
      );
      expect(raisedAgain.sipLots.take(3), raised.sipLots);
      expect(raisedAgain.sipLots.skip(3), const <SipLot>[
        SipLot(
          date: '2026-04-05',
          investedAmount: 20000,
          executionPrice: 160,
          units: 125,
          isHistorical: false,
        ),
        SipLot(
          date: '2026-05-05',
          investedAmount: 20000,
          executionPrice: 160,
          units: 125,
          isHistorical: false,
        ),
      ]);
      expect(investedBy(raisedAgain, DateTime.utc(2026, 5, 20)), 85000);
      expect(investedBy(raisedAgain, DateTime.utc(2026, 6, 5)), 110000);
    });

    test('a raise records only counted installments that it can price', () {
      const HoldingSchedule monthly = HoldingSchedule(
        type: ScheduleType.sip,
        startDate: '2026-01-05',
        contributionAmount: 15000,
      );
      HoldingSchedule raise(
        HoldingSchedule schedule, {
        double? latestPrice = 125,
      }) => ScheduleCalculator.raiseSipAmount(
        schedule,
        20000,
        latestPrice: latestPrice,
        asOf: DateTime.utc(2026, 3, 20),
      );
      for (final double? unusable in <double?>[null, 0, double.nan]) {
        expect(
          raise(monthly, latestPrice: unusable),
          monthly.copyWith(contributionAmount: 20000),
          reason: '$unusable',
        );
      }

      // Units corrected on 10 Feb already include the first two installments.
      final HoldingSchedule corrected = raise(
        monthly.copyWith(reconciledDate: '2026-02-10'),
      );
      expect(corrected.reconciledDate, '2026-02-10');
      expect(corrected.sipLots.single.date, '2026-03-05');

      final HoldingSchedule upcoming = raise(
        monthly.copyWith(startDate: '2026-04-05'),
      );
      expect(upcoming.contributionAmount, 20000);
      expect(upcoming.sipLots, isEmpty);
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

  group('AssetRepository - SIP prices', () {
    test('prices fetched once can be handed back for another amount', () async {
      int requests = 0;
      final AssetRepository repo = AssetRepository(
        _InMemoryAssetDao(),
        StockPriceService(
          StockApi(
            client: MockClient((_) async {
              requests++;
              return _chartResponse(const <String, double>{
                '2026-04-06': 200,
                '2026-05-05': 250,
                '2026-06-05': 400,
              }, latestPrice: 500);
            }),
          ),
        ),
        fxRepositoryForTest(),
      );
      Future<SipPriceResolution> resolve(
        HoldingSchedule schedule, {
        HistoricalPriceSeries? history,
      }) async => (await repo.resolveSipSchedule(
        symbol: 'NIFTYBEES.NS',
        currency: 'INR',
        schedule: schedule,
        asOf: DateTime.utc(2026, 6, 15),
        prefetchedHistory: history,
      )).value;
      const HoldingSchedule typed = HoldingSchedule(
        type: ScheduleType.sip,
        startDate: '2026-04-05',
        contributionAmount: 10000,
      );

      final SipPriceResolution first = await resolve(typed);
      expect(first.schedule.sipLots.map((SipLot l) => l.units), <double>[
        50,
        40,
        25,
      ]);
      expect(first.history, isNotNull);

      final SipPriceResolution second = await resolve(
        typed.copyWith(contributionAmount: 20000),
        history: first.history,
      );
      expect(second.schedule.sipLots.map((SipLot l) => l.units), <double>[
        100,
        80,
        50,
      ]);
      expect(second.latestPrice, 500);
      expect(requests, 1);

      // Once every price is final there is nothing to look up, or to lose.
      final SipPriceResolution settled = await resolve(
        second.schedule,
        history: second.history,
      );
      expect(settled.schedule, second.schedule);
      expect(settled.history, same(first.history));
      expect((await resolve(second.schedule)).history, isNull);
      expect(requests, 1);
    });

    test(
      'a refresh after a raise keeps what the past installment cost',
      () async {
        final DateTime now = DateTime.now();
        final String paidOn = formatIsoDate(
          DateTime.utc(now.year, now.month, now.day - 20),
        );
        final _InMemoryAssetDao dao = _InMemoryAssetDao(<AssetEntity>[
          AssetEntity(
            id: 1,
            portfolioId: 1,
            type: AssetType.mutualFund,
            name: 'Nifty 50 BeES',
            currency: 'INR',
            symbol: 'NIFTYBEES.NS',
            quantity: 0,
            lastPrice: 500,
            schedule: ScheduleCalculator.raiseSipAmount(
              HoldingSchedule(
                type: ScheduleType.sip,
                startDate: paidOn,
                contributionAmount: 15000,
              ),
              20000,
              latestPrice: 500,
            ),
            createdAt: 1,
            updatedAt: 1,
          ),
        ]);
        final AssetRepository repo = AssetRepository(
          dao,
          StockPriceService(
            StockApi(
              client: MockClient(
                (_) async => _chartResponse(<String, double>{
                  paidOn: 400,
                }, latestPrice: 600),
              ),
            ),
          ),
          fxRepositoryForTest(),
        );
        expect(dao.assets.single.value, 15000);

        await repo.refreshAllPrices(1);

        final AssetEntity refreshed = dao.assets.single;
        expect(refreshed.schedule!.contributionAmount, 20000);
        expect(refreshed.schedule!.sipLots, <SipLot>[
          SipLot(
            date: paidOn,
            investedAmount: 15000,
            executionPrice: 400,
            units: 37.5,
            priceDate: paidOn,
          ),
        ]);
        expect(refreshed.value, 22500);
      },
    );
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
      'an EMI that cannot fit the time left is explained in plain words',
      () {
        String? validate(double emi) => LiabilityFormState(
          portfolioId: 1,
          type: LiabilityType.loan,
          name: 'Personal loan',
          currency: 'INR',
          amount: '1000000',
          schedule: HoldingSchedule(
            type: ScheduleType.loanEmi,
            startDate: '2026-06-05',
            loanInputMode: LoanInputMode.emi,
            emiAmount: emi,
            durationValue: 60,
            durationUnit: DurationUnit.months,
          ),
          loading: false,
        ).validate();
        expect(
          validate(5000),
          'This EMI is too low to repay the loan in that time.',
        );
        expect(
          validate(600000),
          'This EMI is too high for that time. Check both.',
        );
        expect(validate(20000), isNull);
      },
    );
  });

  group('Persistence, NetWorthCalculator, & Backup serialization', () {
    test(
      'AppDatabase migrates schema v7 to v8 adding scheduleJson columns',
      () async {
        final _MigrationFakeDb dbFromV7 = _MigrationFakeDb(version: 7);
        await AppDatabase.prepareOpen(dbFromV7);
        expect(AppDatabase.schemaVersion, 8);
        expect(dbFromV7.version, AppDatabase.schemaVersion);
        expect(
          dbFromV7.executed,
          contains('ALTER TABLE assets ADD COLUMN scheduleJson TEXT'),
        );
        expect(
          dbFromV7.executed,
          contains('ALTER TABLE liabilities ADD COLUMN scheduleJson TEXT'),
        );
        expect(
          dbFromV7.executed.any((String sql) => sql.contains('isLocked')),
          isFalse,
        );

        final _MigrationFakeDb dbFromV6 = _MigrationFakeDb(version: 6);
        await AppDatabase.prepareOpen(dbFromV6);
        expect(dbFromV6.version, AppDatabase.schemaVersion);
        expect(
          dbFromV6.executed,
          contains(
            'ALTER TABLE portfolios ADD COLUMN isLocked INTEGER NOT NULL DEFAULT 0',
          ),
        );
        expect(
          dbFromV6.executed,
          contains('ALTER TABLE assets ADD COLUMN scheduleJson TEXT'),
        );
        expect(
          dbFromV6.executed,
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
        final DateTime now = DateTime.now();
        final DateTime todayUtc = DateTime.utc(now.year, now.month, now.day);
        final String cycle1 = formatIsoDate(addCalendarMonths(todayUtc, -2));
        final String cycle2 = formatIsoDate(addCalendarMonths(todayUtc, -1));
        final AssetEntity sipHolding = AssetEntity(
          id: 5,
          portfolioId: 1,
          type: AssetType.mutualFund,
          name: 'Nifty 50 BeES',
          currency: 'INR',
          symbol: 'NIFTYBEES.NS',
          quantity: 100,
          lastPrice: 280.0,
          schedule: HoldingSchedule(
            type: ScheduleType.sip,
            startDate: cycle1,
            frequency: ScheduleFrequency.monthly,
            contributionAmount: 10000,
            sipLots: <SipLot>[
              SipLot(
                date: cycle1,
                investedAmount: 10000,
                executionPrice: 200,
                units: 50,
                priceDate: cycle1,
              ),
              SipLot(
                date: cycle2,
                investedAmount: 10000,
                executionPrice: 250,
                units: 40,
                priceDate: cycle2,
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

  group('PR #87 review regression tests', () {
    test('AssetEditViewModel clears stale sipLots on onStockSelected and onCurrencyChange (lastPrice == null)', () async {
      const HoldingSchedule sip = HoldingSchedule(
        type: ScheduleType.sip,
        startDate: '2026-01-05',
        frequency: ScheduleFrequency.monthly,
        contributionAmount: 1000,
        sipLots: <SipLot>[
          SipLot(
            date: '2026-01-05',
            investedAmount: 1000,
            executionPrice: 100,
            units: 10,
            priceDate: '2026-01-05',
          ),
        ],
      );
      final _InMemoryAssetDao dao = _InMemoryAssetDao(<AssetEntity>[
        AssetEntity(
          id: 42,
          portfolioId: 1,
          type: AssetType.stock,
          name: 'Apple',
          currency: 'USD',
          symbol: 'AAPL',
          quantity: 5,
          lastPrice: null,
          schedule: sip,
          createdAt: 1,
          updatedAt: 1,
        ),
      ]);
      final AssetRepository repo = AssetRepository(
        dao,
        StockPriceService(
          StockApi(client: MockClient((_) async => http.Response('{}', 200))),
        ),
        fxRepositoryForTest(),
      );
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SettingsRepository settings = SettingsRepository(
        await SharedPreferences.getInstance(),
      );
      final AssetEditViewModel vm = AssetEditViewModel(
        assetRepository: repo,
        settingsRepository: settings,
        portfolioId: 1,
        assetId: 42,
      );
      addTearDown(vm.dispose);
      addTearDown(settings.dispose);

      await Future<void>.delayed(Duration.zero);
      expect(vm.form.schedule?.sipLots, hasLength(1));

      // Changing currency while lastPrice == null must clear stale sipLots.
      await vm.onCurrencyChange('INR');
      expect(vm.form.currency, 'INR');
      expect(vm.form.schedule?.sipLots, isEmpty);

      // Re-populate lots and select a different stock from search autocomplete.
      vm.onScheduleChange(sip);
      expect(vm.form.schedule?.sipLots, hasLength(1));
      vm.onStockSelected(
        const StockSearchResult(
          symbol: 'MSFT',
          name: 'Microsoft',
          exchange: 'NMS',
        ),
      );
      expect(vm.form.quoteSymbol, 'MSFT');
      expect(vm.form.schedule?.sipLots, isEmpty);
    });

    test('weekend and same-day SIP cycles stay non-finalized until next trading day closes', () {
      // Saturday 2026-12-12 cycle; on Saturday only Friday 2026-12-11 close exists.
      const HoldingSchedule base = HoldingSchedule(
        type: ScheduleType.sip,
        startDate: '2026-12-12',
        frequency: ScheduleFrequency.monthly,
        contributionAmount: 1000,
      );
      final List<SipLot> weekendLots =
          ScheduleCalculator.resolveSipLotsFromCloses(
            schedule: base,
            dailyClosesByIsoDate: const <String, double>{'2026-12-11': 100.0},
            asOf: DateTime.utc(2026, 12, 12),
          );
      expect(weekendLots, hasLength(1));
      expect(weekendLots.first.priceDate, '2026-12-11');
      expect(weekendLots.first.isHistorical, isFalse);

      // On Monday 2026-12-14 (same day as bar), intraday bar stays non-finalized.
      final List<SipLot> mondayIntraday =
          ScheduleCalculator.resolveSipLotsFromCloses(
            schedule: base.copyWith(sipLots: weekendLots),
            dailyClosesByIsoDate: const <String, double>{
              '2026-12-11': 100.0,
              '2026-12-14': 110.0,
            },
            asOf: DateTime.utc(2026, 12, 14),
          );
      expect(mondayIntraday.first.priceDate, '2026-12-14');
      expect(mondayIntraday.first.isHistorical, isFalse);

      // On Tuesday 2026-12-15, Monday's close upgrades to finalized historical.
      final List<SipLot> tuesdayFinal =
          ScheduleCalculator.resolveSipLotsFromCloses(
            schedule: base.copyWith(sipLots: mondayIntraday),
            dailyClosesByIsoDate: const <String, double>{
              '2026-12-11': 100.0,
              '2026-12-14': 112.0,
            },
            asOf: DateTime.utc(2026, 12, 15),
          );
      expect(tuesdayFinal.first.priceDate, '2026-12-14');
      expect(tuesdayFinal.first.executionPrice, 112.0);
      expect(tuesdayFinal.first.isHistorical, isTrue);
    });

    test('Loan EMI avoids pow overflow, enforces 1200-month bound, and preserves small balances', () {
      final double? maxTenureEmi = ScheduleCalculator.computeEmiFromRate(
        principal: 100000,
        annualRatePercent: 12.0,
        tenureMonths: ScheduleCalculator.maxDurationMonths,
      );
      expect(maxTenureEmi, isNotNull);
      expect(maxTenureEmi!.isFinite, isTrue);

      final LoanRateSolution solvedMax =
          ScheduleCalculator.solveImpliedLoanRate(
            principal: 100000,
            monthlyEmi: maxTenureEmi,
            tenureMonths: ScheduleCalculator.maxDurationMonths,
          );
      expect(solvedMax.isValid, isTrue);
      expect(solvedMax.annualRatePercent, closeTo(12.0, 0.05));

      final LoanRateSolution overBound =
          ScheduleCalculator.solveImpliedLoanRate(
            principal: 100000,
            monthlyEmi: 5000,
            tenureMonths: 2000,
          );
      expect(overBound.isValid, isFalse);
      expect(overBound.errorCode, 'tenure');

      // Small $10 24-month 0% loan: at month 23, true balance is ~$0.4167 (< 0.5).
      const HoldingSchedule smallLoan = HoldingSchedule(
        type: ScheduleType.loanEmi,
        startDate: '2025-01-01',
        loanInputMode: LoanInputMode.rate,
        annualRatePercent: 0.0,
        durationValue: 24,
        durationUnit: DurationUnit.months,
      );
      final ScheduleValuation month23 = ScheduleCalculator.evaluateLoanEmi(
        principal: 10.0,
        schedule: smallLoan,
        asOf: DateTime.utc(2026, 12, 1),
      );
      expect(month23.completedCount, 23);
      expect(month23.isCompleted, isFalse);
      expect(month23.currentValue, closeTo(10.0 / 24.0, 1e-4));

      final ScheduleValuation month24 = ScheduleCalculator.evaluateLoanEmi(
        principal: 10.0,
        schedule: smallLoan,
        asOf: DateTime.utc(2027, 1, 1),
      );
      expect(month24.isCompleted, isTrue);
      expect(month24.currentValue, 0.0);
    });

    testWidgets(
      'ScheduleBuilderScreen Loan EMI toggle preserves precision on 0% small loans and supports biweekly RD',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          _wrapApp(
            const ScheduleBuilderScreen(
              isAsset: false,
              liabilityType: LiabilityType.loan,
              currency: 'USD',
              baseAmountText: '1000',
              initialSchedule: HoldingSchedule(
                type: ScheduleType.loanEmi,
                startDate: '2026-06-05',
                loanInputMode: LoanInputMode.rate,
                annualRatePercent: 0.0,
                durationValue: 12,
                durationUnit: DurationUnit.months,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Finder toggleFinder = find.byKey(
          const ValueKey<String>('toggle-loan-input-mode'),
        );
        await tester.scrollUntilVisible(
          toggleFinder,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(toggleFinder);
        await tester.pumpAndSettle();

        // 1000 / 12 = 83.333... -> ceiled to 83.34 so Apply stays enabled.
        await tester.scrollUntilVisible(
          find.text('83.34'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('83.34'), findsOneWidget);
        final FilledButton applyBtn = tester.widget<FilledButton>(
          find.byKey(const ValueKey<String>('apply-schedule-button')),
        );
        expect(applyBtn.onPressed, isNotNull);

        // RD with biweekly frequency opens without DropdownButton assertion error.
        await tester.pumpWidget(
          _wrapApp(
            const ScheduleBuilderScreen(
              key: ValueKey<String>('rd-biweekly'),
              isAsset: true,
              assetType: AssetType.bankDeposit,
              currency: 'USD',
              baseAmountText: '200',
              initialSchedule: HoldingSchedule(
                type: ScheduleType.recurringDeposit,
                startDate: '2026-01-01',
                frequency: ScheduleFrequency.biweekly,
                annualRatePercent: 5.0,
                durationValue: 12,
                durationUnit: DurationUnit.months,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Bi-weekly'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Bi-weekly'), findsOneWidget);
      },
    );

    test(
      'Malformed scheduleJson degrades cleanly in entity and backup mappers',
      () {
        final AssetEntity asset = AssetEntity.fromMap(<String, Object?>{
          'id': 1,
          'portfolioId': 1,
          'type': 'BANK_DEPOSIT',
          'name': 'FD',
          'currency': 'INR',
          'manualValue': 1000.0,
          'scheduleJson': '{not-valid-json',
          'createdAt': 1,
          'updatedAt': 1,
        });
        expect(asset.schedule, isNull);
        expect(asset.value, 1000.0);

        final LiabilityEntity liability = LiabilityEntity.fromMap(
          <String, Object?>{
            'id': 2,
            'portfolioId': 1,
            'type': 'LOAN',
            'name': 'Car loan',
            'currency': 'INR',
            'amount': 5000.0,
            'scheduleJson': '[]',
            'createdAt': 1,
            'updatedAt': 1,
          },
        );
        expect(liability.schedule, isNull);
        expect(liability.value, 5000.0);

        final AssetEntity fromBackupAsset = backupToAsset(
          const BackupAsset(
            type: 'BANK_DEPOSIT',
            name: 'FD',
            currency: 'INR',
            manualValue: 1000.0,
            schedule: <String, Object?>{'type': 'UNKNOWN_TYPE'},
          ),
          1,
          99,
        );
        expect(fromBackupAsset.schedule, isNull);

        final LiabilityEntity fromBackupLiability = backupToLiability(
          const BackupLiability(
            type: 'LOAN',
            name: 'Car loan',
            currency: 'INR',
            amount: 5000.0,
            schedule: <String, Object?>{'type': 'UNKNOWN_TYPE'},
          ),
          1,
          99,
        );
        expect(fromBackupLiability.schedule, isNull);
      },
    );

    test('StockPriceService.fetchHistoricalCloses normalizes minor currencies and positive gmtoffset dates', () async {
      // ASX .AX opening 10:00 AEDT (UTC+11, gmtoffset=39600) on 2026-01-15
      // has UTC timestamp 2026-01-14T23:00:00Z.
      final int asxBarUtc =
          DateTime.utc(2026, 1, 14, 23, 0).millisecondsSinceEpoch ~/ 1000;
      final MockClient client = MockClient((http.Request request) async {
        if (request.url.path.contains('BHP.AX')) {
          return http.Response(
            jsonEncode(<String, Object?>{
              'chart': <String, Object?>{
                'result': <Object?>[
                  <String, Object?>{
                    'meta': <String, Object?>{
                      'currency': 'AUD',
                      'symbol': 'BHP.AX',
                      'gmtoffset': 39600,
                      'regularMarketPrice': 45.0,
                    },
                    'timestamp': <int>[asxBarUtc],
                    'indicators': <String, Object?>{
                      'quote': <Object?>[
                        <String, Object?>{
                          'close': <double>[44.5],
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
        }
        // LSE GBX / TASE ILA minor currency normalization
        final String rawCurr = request.url.path.contains('TASE')
            ? 'ILA'
            : 'GBX';
        return http.Response(
          jsonEncode(<String, Object?>{
            'chart': <String, Object?>{
              'result': <Object?>[
                <String, Object?>{
                  'meta': <String, Object?>{
                    'currency': rawCurr,
                    'symbol': 'VOD.L',
                    'gmtoffset': 0,
                    'regularMarketPrice': 7500.0,
                  },
                  'timestamp': <int>[
                    DateTime.utc(2026, 1, 15, 8).millisecondsSinceEpoch ~/ 1000,
                  ],
                  'indicators': <String, Object?>{
                    'quote': <Object?>[
                      <String, Object?>{
                        'close': <double>[7250.0],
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

      final StockPriceService service = StockPriceService(
        StockApi(client: client),
      );
      final Result<HistoricalPriceSeries> asx = await service
          .fetchHistoricalCloses(
            'BHP.AX',
            start: DateTime.utc(2026, 1, 15),
            end: DateTime.utc(2026, 1, 16),
          );
      expect(asx.isSuccess, isTrue);
      expect(asx.value.closesByIsoDate.containsKey('2026-01-15'), isTrue);
      expect(asx.value.closesByIsoDate['2026-01-15'], 44.5);

      final Result<HistoricalPriceSeries> gbx = await service
          .fetchHistoricalCloses(
            'VOD.L',
            start: DateTime.utc(2026, 1, 15),
            end: DateTime.utc(2026, 1, 16),
          );
      expect(gbx.isSuccess, isTrue);
      expect(gbx.value.currency, 'GBP');
      expect(gbx.value.closesByIsoDate['2026-01-15'], closeTo(72.5, 1e-6));
      expect(gbx.value.latestPrice, closeTo(75.0, 1e-6));

      final Result<HistoricalPriceSeries> ila = await service
          .fetchHistoricalCloses(
            'TASE.TA',
            start: DateTime.utc(2026, 1, 15),
            end: DateTime.utc(2026, 1, 16),
          );
      expect(ila.isSuccess, isTrue);
      expect(ila.value.currency, 'ILS');
      expect(ila.value.closesByIsoDate['2026-01-15'], closeTo(72.5, 1e-6));
    });

    test('refreshAllPrices deduplicates SIP history fetches and does not clobber concurrent reconciliation', () async {
      final DateTime now = DateTime.now();
      final DateTime todayUtc = DateTime.utc(now.year, now.month, now.day);
      final DateTime pastMonth = addCalendarMonths(todayUtc, -1);
      final String pastIso = formatIsoDate(pastMonth);
      final int pastEpoch =
          DateTime.utc(
            pastMonth.year,
            pastMonth.month,
            pastMonth.day,
            10,
          ).millisecondsSinceEpoch ~/
          1000;

      int historyCalls = 0;
      late _InMemoryAssetDao dao;
      bool simulatedConcurrentReconcile = false;

      final MockClient client = MockClient((http.Request request) async {
        final bool isHistory = request.url.queryParameters.containsKey(
          'period1',
        );
        if (isHistory) {
          historyCalls++;
          if (!simulatedConcurrentReconcile) {
            simulatedConcurrentReconcile = true;
            // Simulate user reconciling asset 1 while refreshAllPrices is in flight.
            dao.assets[0] = dao.assets[0].copyWith(
              quantity: 999,
              schedule: dao.assets[0].schedule!.copyWith(
                reconciledDate: formatIsoDate(todayUtc),
                sipLots: const <SipLot>[],
              ),
            );
          }
        }
        return http.Response(
          jsonEncode(<String, Object?>{
            'chart': <String, Object?>{
              'result': <Object?>[
                <String, Object?>{
                  'meta': <String, Object?>{
                    'currency': 'USD',
                    'symbol': 'VOO',
                    'regularMarketPrice': 520.0,
                  },
                  if (isHistory) 'timestamp': <int>[pastEpoch],
                  if (isHistory)
                    'indicators': <String, Object?>{
                      'quote': <Object?>[
                        <String, Object?>{
                          'close': <double>[500.0],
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

      dao = _InMemoryAssetDao(<AssetEntity>[
        AssetEntity(
          id: 1,
          portfolioId: 1,
          type: AssetType.mutualFund,
          name: 'VOO Account A',
          currency: 'USD',
          symbol: 'VOO',
          quantity: 10,
          lastPrice: 500.0,
          schedule: HoldingSchedule(
            type: ScheduleType.sip,
            startDate: pastIso,
            frequency: ScheduleFrequency.monthly,
            contributionAmount: 1000,
          ),
          createdAt: 1,
          updatedAt: 1,
        ),
        AssetEntity(
          id: 2,
          portfolioId: 1,
          type: AssetType.mutualFund,
          name: 'VOO Account B',
          currency: 'USD',
          symbol: 'VOO',
          quantity: 5,
          lastPrice: 500.0,
          schedule: HoldingSchedule(
            type: ScheduleType.sip,
            startDate: pastIso,
            frequency: ScheduleFrequency.monthly,
            contributionAmount: 500,
          ),
          createdAt: 1,
          updatedAt: 1,
        ),
      ]);

      final AssetRepository repo = AssetRepository(
        dao,
        StockPriceService(StockApi(client: client)),
        fxRepositoryForTest(),
      );

      final PriceRefreshResult result = await repo.refreshAllPrices(1);
      expect(result.updated, 2);
      // Two SIP holdings with the same symbol share one deduplicated history lookup.
      expect(historyCalls, 1);
      // Asset 1's concurrent reconciliation was preserved (not clobbered).
      expect(dao.assets[0].schedule?.reconciledDate, formatIsoDate(todayUtc));
      expect(dao.assets[0].schedule?.sipLots, isEmpty);
      // Asset 2 received its resolved historical lot.
      expect(dao.assets[1].schedule?.sipLots, isNotEmpty);
    });

    testWidgets(
      'hideBalances masks ScheduleGlanceCard, omits Reconcile button, and dialog rejects imprecise input',
      (WidgetTester tester) async {
        final DateTime now = DateTime.now();
        final DateTime todayUtc = DateTime.utc(now.year, now.month, now.day);
        final String cycle1 = formatIsoDate(addCalendarMonths(todayUtc, -1));
        final AssetEntity sipHolding = AssetEntity(
          id: 5,
          portfolioId: 1,
          type: AssetType.mutualFund,
          name: 'Nifty 50 BeES',
          currency: 'INR',
          symbol: 'NIFTYBEES.NS',
          quantity: 100,
          lastPrice: 280.0,
          schedule: HoldingSchedule(
            type: ScheduleType.sip,
            startDate: cycle1,
            frequency: ScheduleFrequency.monthly,
            contributionAmount: 10000,
            sipLots: <SipLot>[
              SipLot(
                date: cycle1,
                investedAmount: 10000,
                executionPrice: 200,
                units: 50,
                priceDate: cycle1,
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
                hideBalances: true,
                primaryLabel: 'Edit asset',
                onPrimary: () {},
                onReconcileSip: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('reconcile-sip-units-button')),
          findsNothing,
        );

        // Verify upcoming SIP Glance footnote does not claim offline refresh is needed.
        final String futureStart = formatIsoDate(
          addCalendarMonths(todayUtc, 1),
        );
        final AssetEntity upcomingSip = sipHolding.copyWith(
          schedule: HoldingSchedule(
            type: ScheduleType.sip,
            startDate: futureStart,
            frequency: ScheduleFrequency.monthly,
            contributionAmount: 10000,
          ),
        );
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: ScheduleGlanceCard(asset: upcomingSip, hideBalances: false),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('First SIP scheduled for'), findsOneWidget);
        expect(find.textContaining('Refresh prices online'), findsNothing);

        // Verify showReconcileSipUnitsDialog rejects precision-losing inputs and masks when hidden.
        double? dialogResult;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (BuildContext context) => ElevatedButton(
                  onPressed: () async {
                    dialogResult = await showReconcileSipUnitsDialog(
                      context,
                      asset: sipHolding,
                      hideBalances: true,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(find.text('100'), findsNothing);
        await tester.enterText(
          find.byType(TextField),
          '1234567890123456789012345',
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('confirm-reconcile-sip-units')),
        );
        await tester.pumpAndSettle();
        expect(find.text(numberPrecisionError), findsOneWidget);
        expect(dialogResult, isNull);
      },
    );

    test('schedule localization keys translate in non-English locales', () {
      const List<String> sampleKeys = <String>[
        'Growth & interest',
        'SIP schedule',
        'EMI repayment schedule',
        'Reconcile units with broker',
        'Bi-weekly',
        'Paid every 2 weeks',
        'Monthly deposit',
        'SIP schedule completed.',
        'First SIP scheduled for {date}.',
        'Duration cannot exceed 100 years (1,200 months).',
      ];
      for (final Locale locale in AppLocalizations.supportedLocales.skip(1)) {
        final AppLocalizations l10n = AppLocalizations(locale);
        for (final String key in sampleKeys) {
          expect(l10n.text(key).trim(), isNotEmpty, reason: '$locale: $key');
          expect(l10n.text(key), isNot(key), reason: '$locale: $key');
        }
      }
    });
  });
}
