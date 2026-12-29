import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show Intl;
import 'package:okanzo/data/local/dao/asset_dao.dart';
import 'package:okanzo/data/local/dao/liability_dao.dart';
import 'package:okanzo/data/local/entity/asset_entity.dart';
import 'package:okanzo/data/local/entity/liability_entity.dart';
import 'package:okanzo/data/local/entity/portfolio_entity.dart';
import 'package:okanzo/data/remote/stock/stock_price_service.dart';
import 'package:okanzo/data/remote/stock/stock_search_service.dart';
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
import 'package:okanzo/l10n/app_localizations.dart';
import 'package:okanzo/ui/asset/asset_edit_screen.dart';
import 'package:okanzo/ui/asset/asset_form_state.dart'
    show numberPrecisionError;
import 'package:okanzo/ui/components/form_components.dart';
import 'package:okanzo/ui/components/holding_glance_dialog.dart';
import 'package:okanzo/ui/home/category_groups.dart';
import 'package:okanzo/ui/home/holding_details.dart';
import 'package:okanzo/ui/home/home_screen.dart';
import 'package:okanzo/ui/liability/liability_edit_screen.dart';
import 'package:okanzo/ui/schedule/correct_units_dialog.dart';
import 'package:okanzo/ui/schedule/schedule_copy.dart' show scheduleDate;
import 'package:okanzo/ui/schedule/schedule_entry_tile.dart';
import 'package:okanzo/ui/theme/theme.dart';
import 'package:okanzo/util/result.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_snapshot_repository.dart';

/// ₹500,000 at 7.25% compounded quarterly, for two years from 9 Dec 2025.
const AssetEntity _fixedDeposit = AssetEntity(
  id: 1,
  portfolioId: 1,
  type: AssetType.bankDeposit,
  name: 'HDFC deposit',
  currency: 'INR',
  manualValue: 500000,
  schedule: HoldingSchedule(
    type: ScheduleType.fixedDeposit,
    startDate: '2025-12-09',
    annualRatePercent: 7.25,
    durationValue: 24,
  ),
  createdAt: 0,
  updatedAt: 0,
);

/// ₹10,000 a month at 6.7% compounded quarterly, for three years from 1 Oct
/// 2025.
const AssetEntity _recurringDeposit = AssetEntity(
  id: 2,
  portfolioId: 1,
  type: AssetType.bankDeposit,
  name: 'Holiday fund',
  currency: 'INR',
  manualValue: 10000,
  schedule: HoldingSchedule(
    type: ScheduleType.recurringDeposit,
    startDate: '2025-10-01',
    annualRatePercent: 6.7,
    durationValue: 36,
  ),
  createdAt: 0,
  updatedAt: 0,
);

/// 172.7 units from before a SIP of ₹15,000 a month from 5 Apr 2026. Each
/// installment so far bought 60 units at ₹250. A unit is worth ₹275 now.
final AssetEntity _sip = AssetEntity(
  id: 3,
  portfolioId: 1,
  type: AssetType.mutualFund,
  name: 'Nifty 50 BeES',
  currency: 'INR',
  symbol: 'NIFTYBEES.NS',
  quantity: 172.7,
  lastPrice: 275,
  schedule: HoldingSchedule(
    type: ScheduleType.sip,
    startDate: '2026-04-05',
    contributionAmount: 15000,
    sipLots: <SipLot>[
      for (int month = 4; month <= 12; month++)
        SipLot(
          date: '2026-${'$month'.padLeft(2, '0')}-05',
          investedAmount: 15000,
          executionPrice: 250,
          units: 60,
        ),
    ],
  ),
  createdAt: 0,
  updatedAt: 0,
);

/// The same SIP, planned to end with its ninth installment.
final AssetEntity _completedSip = _sip.copyWith(
  schedule: HoldingSchedule(
    type: ScheduleType.sip,
    startDate: '2026-04-05',
    durationValue: 9,
    contributionAmount: 15000,
    sipLots: _sip.schedule!.sipLots,
  ),
);

/// ₹3,200,000 owed on [startDate], repaid at ₹34,500 a month over 12 years.
LiabilityEntity _loanFrom(String startDate) => LiabilityEntity(
  id: 1,
  portfolioId: 1,
  type: LiabilityType.mortgage,
  name: 'Home loan',
  currency: 'INR',
  amount: 3200000,
  schedule: HoldingSchedule(
    type: ScheduleType.loanEmi,
    startDate: startDate,
    emiAmount: 34500,
    durationValue: 144,
  ),
  createdAt: 0,
  updatedAt: 0,
);

final LiabilityEntity _loan = _loanFrom('2026-06-05');

/// One year into [_fixedDeposit], nine installments into [_sip] and six EMIs
/// into [_loan].
final DateTime _day = DateTime(2026, 12, 9);

class _AssetTable extends Fake implements AssetDao {
  List<AssetEntity> rows = <AssetEntity>[];
  bool writable = true;
  final StreamController<void> changes = StreamController<void>.broadcast();

  @override
  Stream<List<AssetEntity>> observeForPortfolio(int portfolioId) async* {
    yield rows;
    yield* changes.stream.map((_) => rows);
  }

  @override
  Future<List<AssetEntity>> getForPortfolio(int portfolioId) async => rows;

  @override
  Future<AssetEntity?> getById(int id) async =>
      rows.where((AssetEntity row) => row.id == id).firstOrNull;

  @override
  Future<void> update(AssetEntity asset) async {
    if (!writable) throw StateError('Disk full');
    rows = <AssetEntity>[
      for (final AssetEntity row in rows) row.id == asset.id ? asset : row,
    ];
    changes.add(null);
  }
}

class _LiabilityTable extends Fake implements LiabilityDao {
  List<LiabilityEntity> rows = <LiabilityEntity>[];

  @override
  Stream<List<LiabilityEntity>> observeForPortfolio(int portfolioId) =>
      Stream<List<LiabilityEntity>>.value(rows);

  @override
  Future<LiabilityEntity?> getById(int id) async =>
      rows.where((LiabilityEntity row) => row.id == id).firstOrNull;
}

class _Portfolios extends Fake implements PortfolioRepository {
  @override
  Future<int> ensureDefaultPortfolio([
    String defaultName = 'My Portfolio',
  ]) async => 1;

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
}

class _Rates extends Fake implements FxRepository {
  @override
  Stream<CurrencyConverter> get converter => Stream<CurrencyConverter>.value(
    const CurrencyConverter(<String, double>{'INR': 80}),
  );

  @override
  Future<Result<void>> ensureFreshRates([int maxAgeMillis = 0]) async =>
      Result<void>.success(null);
}

class _Prices extends Fake implements StockPriceService {}

class _Search extends Fake implements StockSearchService {}

/// Real repositories over tables in memory, on [_day].
class _Container extends Fake implements AppContainer {
  _Container(this.settingsRepository);

  final _AssetTable assets = _AssetTable();
  final _LiabilityTable liabilities = _LiabilityTable();
  DateTime now = _day;

  @override
  DateTime Function() get clock =>
      () => now;

  @override
  final SettingsRepository settingsRepository;

  @override
  final PortfolioRepository portfolioRepository = _Portfolios();

  @override
  final FxRepository fxRepository = _Rates();

  @override
  late final AssetRepository assetRepository = AssetRepository(
    assets,
    _Prices(),
    fxRepository,
  );

  @override
  late final LiabilityRepository liabilityRepository = LiabilityRepository(
    liabilities,
  );

  @override
  final PortfolioSnapshotRepository snapshotRepository =
      FakeSnapshotRepository();

  @override
  final StockSearchService stockSearchService = _Search();
}

/// A [page] fills the screen by itself, as the app opens it.
Widget _app(
  Widget home, {
  Locale? locale,
  double textScale = 1,
  bool page = false,
}) => MaterialApp(
  theme: buildTheme(brightness: Brightness.dark),
  locale: locale,
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  builder: (BuildContext context, Widget? child) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: page ? home : Scaffold(body: home),
);

Widget _details({
  AssetEntity? asset,
  LiabilityEntity? liability,
  required DateTime asOf,
}) => HoldingGlanceDialog(
  asset: asset,
  liability: liability,
  portfolioName: 'Personal',
  hideBalances: false,
  asOf: asOf,
  primaryLabel: 'Edit',
  onPrimary: () {},
);

void _useScreen(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

/// Everything [surface] says, in reading order.
List<String> _textIn(WidgetTester tester, Finder surface) => <String>[
  for (final Text text in tester.widgetList<Text>(
    find.descendant(of: surface, matching: find.byType(Text)),
  ))
    text.data ?? text.textSpan!.toPlainText(),
];

/// Everything on screen, seen or heard.
String _toldBy(WidgetTester tester) => <String>[
  ..._textIn(tester, find.byType(MaterialApp)),
  for (final SemanticsNode node
      in tester.semantics.simulatedAccessibilityTraversal())
    if (node.getSemanticsData() case final SemanticsData data)
      '${data.label}\n${data.value}\n${data.hint}\n${data.tooltip}',
].join('\n');

List<String> _card(WidgetTester tester) => _textIn(
  tester,
  find.byKey(const ValueKey<String>('holding-schedule-glance-card')),
);

void main() {
  final String? originalLocale = Intl.defaultLocale;
  setUpAll(() => Intl.defaultLocale = 'en_US');
  tearDownAll(() => Intl.defaultLocale = originalLocale);

  late _Container container;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'base_currency': 'INR',
    });
    final SettingsRepository settings = SettingsRepository(
      await SharedPreferences.getInstance(),
    );
    addTearDown(settings.dispose);
    container = _Container(settings);
    addTearDown(container.assets.changes.close);
  });

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) =>
      tap(tester, find.byKey(ValueKey<String>(key)));

  /// Opens Home with every one of the [liabilities] or assets listed.
  Future<void> openHome(
    WidgetTester tester, {
    bool liabilities = false,
    Locale? locale,
    double textScale = 1,
  }) async {
    await tester.pumpWidget(
      AppScope(
        key: UniqueKey(),
        container: container,
        child: _app(
          HomeScreen(
            onOpenAssetEditor: (_, _) {},
            onOpenLiabilityEditor: (_, _) {},
            onManagePortfolios: () {},
            onOpenSettings: () {},
          ),
          locale: locale,
          textScale: textScale,
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (liabilities) await tapKey(tester, 'home-liabilities-tab');
    await tapKey(tester, 'home-expand-all-toggle');
  }

  group('Entry tile', () {
    testWidgets('offers each holding a schedule in its own words', (
      WidgetTester tester,
    ) async {
      Future<void> expectOffer(
        ScheduleEntryTile tile, {
        required String title,
        required String subtitle,
      }) async {
        await tester.pumpWidget(_app(tile));
        expect(find.text('$title (optional)', findRichText: true), findsOne);
        expect(find.text(subtitle), findsOne);
        expect(find.text('Add'), findsOne);
      }

      await expectOffer(
        ScheduleEntryTile(
          assetType: AssetType.bankDeposit,
          currency: 'INR',
          onTap: () {},
        ),
        title: 'Deposit schedule',
        subtitle: 'Add interest or regular deposits automatically',
      );
      await expectOffer(
        ScheduleEntryTile(
          assetType: AssetType.mutualFund,
          currency: 'INR',
          onTap: () {},
        ),
        title: 'SIP schedule',
        subtitle: 'Invest a fixed amount at regular intervals',
      );
      await expectOffer(
        ScheduleEntryTile(currency: 'INR', onTap: () {}),
        title: 'EMI repayment schedule',
        subtitle: 'Lower the balance with every EMI',
      );
    });

    testWidgets('sums up an active schedule and is one button all over', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      int taps = 0;
      await tester.pumpWidget(
        _app(
          Align(
            alignment: Alignment.topCenter,
            child: ScheduleEntryTile(
              currency: 'INR',
              schedule: _loan.schedule,
              valuation: _loan.evaluateSchedule(asOf: _day),
              onTap: () => taps++,
            ),
          ),
        ),
      );
      final Finder tile = find.byKey(
        const ValueKey<String>('schedule-entry-tile'),
      );

      expect(
        tester.getSemantics(tile),
        isSemantics(
          label:
              'EMI repayment schedule\n₹34,500 / month · 138 months left\nEdit',
          isButton: true,
          hasTapAction: true,
        ),
      );
      final Rect area = tester.getRect(tile);
      expect(area.height, greaterThanOrEqualTo(48));
      await tester.tapAt(area.topLeft + const Offset(8, 8));
      await tester.tapAt(area.bottomRight - const Offset(8, 8));
      expect(taps, 2);
      semantics.dispose();
    });
  });

  group('Schedule card', () {
    testWidgets('follows a Fixed Deposit until it matures', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(_app(_details(asset: _fixedDeposit, asOf: _day)));
      expect(_card(tester), <String>[
        'Fixed deposit',
        '7.25% p.a.',
        'Dec 9, 2025',
        'Dec 9, 2027',
        'Deposit amount',
        '₹500,000',
        'Interest so far',
        '+₹37,248',
        'At maturity',
        '₹577,270',
      ]);

      await tester.pumpWidget(
        _app(_details(asset: _fixedDeposit, asOf: DateTime(2028))),
      );
      expect(_card(tester), <String>[
        'Fixed deposit',
        'Matured',
        'Dec 9, 2025',
        'Dec 9, 2027',
        'Deposit amount',
        '₹500,000',
        'Interest so far',
        '+₹77,270',
        'At maturity',
        '₹577,270',
        'Matured on Dec 9, 2027. Edit to renew or record withdrawal.',
      ]);
    });

    testWidgets('follows a Recurring Deposit until it matures', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        _app(_details(asset: _recurringDeposit, asOf: DateTime(2026, 12))),
      );
      expect(_card(tester), <String>[
        'Recurring deposit',
        '15 of 36 paid',
        'Oct 1, 2025',
        'Oct 1, 2028',
        'Deposited so far',
        '₹150,000',
        'Interest so far',
        '+₹5,973',
        'Next deposit',
        'Jan 1, 2027',
        'At maturity',
        '₹399,492',
      ]);

      await tester.pumpWidget(
        _app(_details(asset: _recurringDeposit, asOf: DateTime(2029))),
      );
      expect(_card(tester), <String>[
        'Recurring deposit',
        'Matured',
        'Oct 1, 2025',
        'Oct 1, 2028',
        'Deposited so far',
        '₹360,000',
        'Interest so far',
        '+₹39,492',
        'At maturity',
        '₹399,492',
        'Matured on Oct 1, 2028. Edit to renew or record withdrawal.',
      ]);
    });

    testWidgets('follows a SIP until its last installment', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(_app(_details(asset: _sip, asOf: _day)));
      expect(_card(tester), <String>[
        'SIP',
        '₹15,000 / month',
        'Invested',
        '₹135,000',
        'Worth now',
        '₹148,500',
        'Gain / loss',
        '+₹13,500 (+10.0%)',
        'Next SIP',
        'Jan 5, 2027',
      ], reason: 'an ongoing SIP has no end to show progress towards');

      await tester.pumpWidget(_app(_details(asset: _completedSip, asOf: _day)));
      expect(_card(tester), <String>[
        'SIP',
        'Completed',
        'Apr 5, 2026',
        'Dec 5, 2026',
        'Invested',
        '₹135,000',
        'Worth now',
        '₹148,500',
        'Gain / loss',
        '+₹13,500 (+10.0%)',
      ]);
    });

    testWidgets('follows a loan until it is paid off', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(_app(_details(liability: _loan, asOf: _day)));
      expect(_card(tester), <String>[
        'EMI repayment schedule',
        '138 months left',
        'Jun 5, 2026',
        'Jun 5, 2038',
        'Monthly EMI',
        '₹34,500',
        'Interest rate',
        '7.92% p.a.',
        'Principal repaid',
        '₹81,600',
        'Next EMI',
        'Jan 5, 2027',
      ]);

      await tester.pumpWidget(
        _app(_details(liability: _loan, asOf: DateTime(2039))),
      );
      expect(_card(tester), <String>[
        'EMI repayment schedule',
        'Paid off',
        'Jun 5, 2026',
        'Jun 5, 2038',
        'Monthly EMI',
        '₹34,500',
        'Interest rate',
        '7.92% p.a.',
        'Principal repaid',
        '₹3,200,000',
        'Loan balance reached zero on Jun 5, 2038.',
      ]);
    });

    testWidgets('waits for the next installment once units are corrected', (
      WidgetTester tester,
    ) async {
      final AssetEntity corrected = _sip.copyWith(
        quantity: 700,
        schedule: _sip.schedule!.copyWith(
          reconciledDate: '2026-12-09',
          sipLots: const <SipLot>[],
        ),
      );
      await tester.pumpWidget(_app(_details(asset: corrected, asOf: _day)));
      expect(_card(tester), <String>[
        'SIP',
        '₹15,000 / month',
        'Next SIP',
        'Jan 5, 2027',
      ]);

      await tester.pumpWidget(
        _app(_details(asset: corrected, asOf: DateTime(2027, 1, 5))),
      );
      expect(_card(tester), <String>[
        'SIP',
        '₹15,000 / month',
        'Invested',
        '₹15,000',
        'Worth now',
        '₹15,000',
        'Gain / loss',
        '+₹0 (+0.0%)',
        'Next SIP',
        'Feb 5, 2027',
        'Some installments use the latest price until their closing price is available.',
      ], reason: 'the new installment has no closing price yet');
    });

    testWidgets('says no more than is known', (WidgetTester tester) async {
      await tester.pumpWidget(
        _app(_details(asset: _fixedDeposit, asOf: DateTime(2025, 12))),
      );
      expect(_card(tester).take(2), <String>['Fixed deposit', 'Upcoming']);

      final AssetEntity openEnded = _fixedDeposit.copyWith(
        schedule: const HoldingSchedule(
          type: ScheduleType.fixedDeposit,
          startDate: '2025-12-09',
          annualRatePercent: 7.25,
        ),
      );
      await tester.pumpWidget(_app(_details(asset: openEnded, asOf: _day)));
      expect(_card(tester), <String>[
        'Fixed deposit',
        '7.25% p.a.',
        'Deposit amount',
        '₹500,000',
        'Interest so far',
        '+₹37,248',
        'In 1 year',
        '₹577,270',
      ], reason: 'a deposit without an end has no progress to show');

      const AssetEntity unpriced = AssetEntity(
        id: 4,
        portfolioId: 1,
        type: AssetType.mutualFund,
        name: 'Unpriced fund',
        currency: 'INR',
        symbol: 'NEWFUND.NS',
        quantity: 0,
        schedule: HoldingSchedule(
          type: ScheduleType.sip,
          startDate: '2026-11-05',
          contributionAmount: 15000,
        ),
        createdAt: 0,
        updatedAt: 0,
      );
      await tester.pumpWidget(_app(_details(asset: unpriced, asOf: _day)));
      expect(_card(tester), <String>[
        'SIP',
        '₹15,000 / month',
        'Invested',
        '₹30,000',
        'Next SIP',
        'Jan 5, 2027',
      ], reason: 'there is no latest price to stand in for a closing price');
    });
  });

  group('Holding details', () {
    testWidgets('say that a deposit or loan is worked out from its schedule', (
      WidgetTester tester,
    ) async {
      for (final Widget details in <Widget>[
        _details(asset: _fixedDeposit.copyWith(updatedAt: 1), asOf: _day),
        _details(asset: _recurringDeposit.copyWith(updatedAt: 1), asOf: _day),
        _details(liability: _loan.copyWith(updatedAt: 1), asOf: _day),
      ]) {
        await tester.pumpWidget(_app(details));
        // The day it was last edited says nothing about how current it is.
        expect(find.text('Calculated from schedule'), findsOne);
        expect(find.byIcon(Icons.edit_outlined), findsNothing);
      }
    });

    testWidgets('list the units and average price of a SIP', (
      WidgetTester tester,
    ) async {
      List<String> rows() => _textIn(tester, find.byType(Dialog));

      await tester.pumpWidget(_app(_details(asset: _sip, asOf: _day)));
      expect(
        rows(),
        containsAllInOrder(<String>[
          'Quantity',
          '712.7 (172.7 + 540 SIP)',
          'Last price',
          '₹275.00',
          'Average SIP price',
          '₹250.00',
        ]),
      );

      await tester.pumpWidget(
        _app(_details(asset: _sip.copyWith(quantity: 0), asOf: _day)),
      );
      expect(rows(), containsAllInOrder(<String>['Quantity', '540']));

      await tester.pumpWidget(
        _app(_details(asset: _sip, asOf: DateTime(2026, 4))),
      );
      expect(rows(), containsAllInOrder(<String>['Quantity', '172.7']));
      expect(
        find.text('Average SIP price'),
        findsNothing,
        reason: 'the SIP has not bought anything yet',
      );
    });

    testWidgets('stay on the day of their headline past midnight', (
      WidgetTester tester,
    ) async {
      container.now = DateTime(2026, 9, 4, 23, 55);
      container.assets.rows = <AssetEntity>[_sip];
      await openHome(tester);

      // An installment falls due while Home still shows the evening before.
      container.now = DateTime(2026, 9, 5, 0, 5);
      await tap(tester, find.text(_sip.name));
      expect(
        _textIn(tester, find.byType(Dialog)),
        containsAllInOrder(<String>[
          '₹129,993',
          'Invested',
          '₹75,000',
          'Next SIP',
          'Sep 5, 2026',
          'Quantity',
          '472.7 (172.7 + 300 SIP)',
        ]),
      );
      await tapKey(tester, 'correct-units-button');
      expect(
        _textIn(tester, find.byType(AlertDialog)),
        containsAllInOrder(<String>['SIP units (5)', '+300']),
      );

      await tester.enterText(find.byType(TextField), '450');
      await tapKey(tester, 'confirm-correct-units');
      await tap(tester, find.text(_sip.name));
      expect(
        _card(tester),
        containsAllInOrder(<String>['Invested', '₹15,000']),
        reason: 'the corrected total did not include the new installment',
      );
    });

    testWidgets('tell no amount or unit while balances are hidden', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await container.settingsRepository.setHideBalances(true);
      container.assets.rows = <AssetEntity>[
        _fixedDeposit,
        _recurringDeposit,
        _completedSip,
      ];
      container.liabilities.rows = <LiabilityEntity>[_loan];

      void expectNothingTold() {
        final String told = _toldBy(tester);
        expect(told, contains('••••'));
        expect(told, isNot(contains(RegExp(r'₹\s*\d'))));
        for (final String units in <String>['712.7', '172.7', '540']) {
          expect(told, isNot(contains(units)));
        }
      }

      for (final DateTime day in <DateTime>[
        DateTime(2026, 9),
        DateTime(2039),
      ]) {
        container.now = day;
        for (final bool liabilities in <bool>[false, true]) {
          await openHome(tester, liabilities: liabilities);
          expectNothingTold();
          for (final String name
              in liabilities
                  ? <String>[_loan.name]
                  : <String>[
                      for (final AssetEntity asset in container.assets.rows)
                        asset.name,
                    ]) {
            await tap(tester, find.text(name));
            expectNothingTold();
            expect(find.text('Correct units'), findsNothing);
            await tapKey(tester, 'close-holding-details');
          }
        }
      }
      semantics.dispose();
    });

    testWidgets('say how often a SIP invests while its amount is hidden', (
      WidgetTester tester,
    ) async {
      await container.settingsRepository.setHideBalances(true);
      container.assets.rows = <AssetEntity>[_sip];
      await openHome(tester);
      await tap(tester, find.text(_sip.name));

      expect(_card(tester), <String>[
        'SIP',
        'Monthly',
        'Invested',
        '••••',
        'Worth now',
        '••••',
        'Gain / loss',
        '+10.0%',
        'Next SIP',
        'Jan 5, 2027',
      ]);
    });

    testWidgets('keep Edit in reach on a small phone', (
      WidgetTester tester,
    ) async {
      _useScreen(tester, const Size(360, 740));
      for (final (AssetEntity? asset, LiabilityEntity? liability)
          in <(AssetEntity?, LiabilityEntity?)>[
            (_fixedDeposit, null),
            (_recurringDeposit, null),
            (_sip, null),
            (null, _loan),
          ]) {
        await tester.pumpWidget(
          _app(
            Builder(
              builder: (BuildContext context) => TextButton(
                onPressed: () => showHoldingDetails(
                  context,
                  asset: asset,
                  liability: liability,
                  portfolioName: 'Personal',
                  hideBalances: false,
                  baseCurrency: 'INR',
                  convertedValue: 100,
                  portfolioSectionTotal: 400,
                  asOf: _day,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final String edit = asset != null ? 'Edit asset' : 'Edit liability';
        expect(find.text(edit).hitTestable(), findsOne);
        await tester.tap(find.text(edit));
        await tester.pumpAndSettle();
        expect(find.byType(HoldingGlanceDialog), findsNothing);
      }
    });

    testWidgets('keep Edit above Delete when there is no schedule', (
      WidgetTester tester,
    ) async {
      const AssetEntity savings = AssetEntity(
        id: 1,
        portfolioId: 1,
        type: AssetType.bankDeposit,
        name: 'Savings',
        currency: 'INR',
        manualValue: 500000,
        createdAt: 0,
        updatedAt: 0,
      );
      _useScreen(tester, const Size(360, 740));
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => showHoldingDetails(
                context,
                asset: savings,
                portfolioName: 'Personal',
                hideBalances: false,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(
        tester.getBottomLeft(find.text('Edit asset')).dy,
        lessThan(tester.getTopLeft(find.text('Delete asset')).dy),
      );
    });
  });

  group('Correct units', () {
    const String explanation =
        'Enter all units you hold today, including every installment up to '
        'Dec 5, 2026. Later ones are added automatically.';

    Future<void> openDialog(WidgetTester tester) async {
      container.assets.rows = <AssetEntity>[_sip];
      await openHome(tester);
      await tap(tester, find.text(_sip.name));
      await tapKey(tester, 'correct-units-button');
    }

    testWidgets('start over from the total on a statement', (
      WidgetTester tester,
    ) async {
      await openDialog(tester);
      expect(
        _textIn(tester, find.byType(AlertDialog)),
        containsAllInOrder(<String>[
          'NIFTYBEES.NS',
          'Correct units',
          explanation,
          'Existing units',
          '172.7',
          'SIP units (9)',
          '+540',
          'Total units held',
        ]),
      );
      expect(find.widgetWithText(TextField, '712.7'), findsOne);

      await tester.enterText(find.byType(TextField), '700.25');
      await tapKey(tester, 'confirm-correct-units');

      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Updated Nifty 50 BeES to 700.25 units.'), findsOne);
      await tap(tester, find.text(_sip.name));
      expect(_card(tester), <String>[
        'SIP',
        '₹15,000 / month',
        'Next SIP',
        'Jan 5, 2027',
        'Correct units',
      ]);
    });

    testWidgets('keep what they were when they cannot be saved', (
      WidgetTester tester,
    ) async {
      container.assets.writable = false;
      await openDialog(tester);
      await tester.enterText(find.byType(TextField), '700.25');
      await tapKey(tester, 'confirm-correct-units');

      expect(find.text('Could not save units.'), findsOne);
      await tap(tester, find.text(_sip.name));
      expect(
        _card(tester),
        containsAllInOrder(<String>['Invested', '₹135,000']),
      );
    });

    testWidgets('stay off screen if balances were hidden meanwhile', (
      WidgetTester tester,
    ) async {
      await openDialog(tester);
      await tester.enterText(find.byType(TextField), '700.25');
      await container.settingsRepository.setHideBalances(true);
      await tapKey(tester, 'confirm-correct-units');

      expect(find.text('Updated Nifty 50 BeES.'), findsOne);
      expect(find.textContaining('700.25'), findsNothing);
    });

    testWidgets('have to be a number that can be stored', (
      WidgetTester tester,
    ) async {
      await openDialog(tester);
      for (final (String input, String error) in <(String, String)>[
        ('', 'Enter a valid non-negative number of units'),
        ('1234567890123456789012345', numberPrecisionError),
      ]) {
        await tester.enterText(find.byType(TextField), input);
        await tapKey(tester, 'confirm-correct-units');
        expect(find.text(error), findsOne);

        await tester.enterText(find.byType(TextField), '1');
        await tester.pump();
        expect(find.text(error), findsNothing);
      }
      expect(container.assets.rows, <AssetEntity>[_sip]);
    });

    testWidgets('are not guessed while nobody knows what the SIP has bought', (
      WidgetTester tester,
    ) async {
      container.assets.rows = <AssetEntity>[
        const AssetEntity(
          id: 4,
          portfolioId: 1,
          type: AssetType.mutualFund,
          name: 'Unpriced fund',
          currency: 'INR',
          symbol: 'NEWFUND.NS',
          quantity: 100,
          schedule: HoldingSchedule(
            type: ScheduleType.sip,
            startDate: '2026-11-05',
            contributionAmount: 15000,
          ),
          createdAt: 0,
          updatedAt: 0,
        ),
      ];
      await openHome(tester);
      await tap(tester, find.text('Unpriced fund'));
      await tapKey(tester, 'correct-units-button');
      expect(
        _textIn(tester, find.byType(AlertDialog)),
        containsAllInOrder(<String>['SIP units (2)', '—']),
      );
      final TextField total = tester.widget<TextField>(find.byType(TextField));
      expect(total.controller!.text, isEmpty);

      await tester.enterText(find.byType(TextField), '100');
      await tapKey(tester, 'confirm-correct-units');
      expect(
        container.assets.rows.single.schedule!.reconciledDate,
        formatIsoDate(_day),
      );
    });

    testWidgets('go back to the details when nothing is corrected', (
      WidgetTester tester,
    ) async {
      for (final String way in <String>['Cancel', 'Save']) {
        await openDialog(tester);
        await tap(tester, find.text(way));

        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byType(HoldingGlanceDialog), findsOne, reason: way);
        expect(container.assets.rows, <AssetEntity>[_sip], reason: way);
      }
    });
  });

  group('Home rows', () {
    String asset(
      AssetEntity asset, {
      DateTime? asOf,
      bool hideBalances = false,
      String baseCurrency = 'INR',
    }) => assetSubtitle(
      asset,
      baseCurrency,
      hideBalances: hideBalances,
      asOf: asOf ?? _day,
    );
    String liability({
      DateTime? asOf,
      bool hideBalances = false,
      String baseCurrency = 'INR',
    }) => liabilitySubtitle(
      _loan,
      baseCurrency,
      hideBalances: hideBalances,
      asOf: asOf ?? _day,
    );

    test('say where each schedule stands', () {
      expect(asset(_fixedDeposit), 'FD · 7.25% p.a. · +₹37,248');
      expect(asset(_recurringDeposit), 'RD · 15 of 36 paid');
      expect(asset(_sip), '712.7 × NIFTYBEES.NS · SIP');
      expect(liability(), '138 months left');
    });

    test('say when a schedule has finished', () {
      final DateTime later = DateTime(2039);

      expect(asset(_fixedDeposit, asOf: later), 'FD · 7.25% p.a. · Matured');
      expect(asset(_recurringDeposit, asOf: later), 'RD · Matured');
      expect(asset(_completedSip), '712.7 × NIFTYBEES.NS · SIP · Completed');
      expect(liability(asOf: later), 'Paid off');
    });

    test('leave out money and units while balances are hidden', () {
      expect(asset(_fixedDeposit, hideBalances: true), 'FD · 7.25% p.a.');
      expect(
        asset(_recurringDeposit, hideBalances: true),
        'RD · 15 of 36 paid',
      );
      expect(asset(_sip, hideBalances: true), 'NIFTYBEES.NS · SIP');
      expect(liability(hideBalances: true), '138 months left');
    });

    testWidgets('are never cut short on a narrow phone', (
      WidgetTester tester,
    ) async {
      _useScreen(tester, const Size(360, 2400));
      container.assets.rows = <AssetEntity>[
        _fixedDeposit,
        _recurringDeposit,
        _completedSip,
      ];
      container.liabilities.rows = <LiabilityEntity>[_loan];
      for (final Locale locale in const <Locale>[
        Locale('en'),
        Locale('de'),
        Locale('ar'),
      ]) {
        final String Function(String) localize = AppLocalizations(locale).text;
        for (final double textScale in <double>[1, 1.5]) {
          for (final bool liabilities in <bool>[false, true]) {
            await openHome(
              tester,
              liabilities: liabilities,
              locale: locale,
              textScale: textScale,
            );
            for (final String fact
                in liabilities
                    ? <String>[
                        liabilitySubtitle(
                          _loan,
                          'INR',
                          localize: localize,
                          asOf: _day,
                        ),
                      ]
                    : <String>[
                        for (final AssetEntity asset in container.assets.rows)
                          assetSubtitle(
                            asset,
                            'INR',
                            localize: localize,
                            asOf: _day,
                          ),
                      ]) {
              final RenderParagraph line = tester.renderObject(find.text(fact));
              expect(
                line.didExceedMaxLines,
                isFalse,
                reason: '"$fact" in $locale at $textScale',
              );
            }
          }
        }
      }
    });

    testWidgets('keep units, ticker and SIP in order in Arabic', (
      WidgetTester tester,
    ) async {
      container.assets.rows = <AssetEntity>[_sip];
      await openHome(tester, locale: const Locale('ar'));

      const String fact = '712.7 × NIFTYBEES.NS · SIP';
      final RenderParagraph line = tester.renderObject(find.text(fact));
      double left(String part) {
        final int start = fact.indexOf(part);
        return line
            .getBoxesForSelection(
              TextSelection(
                baseOffset: start,
                extentOffset: start + part.length,
              ),
            )
            .first
            .left;
      }

      expect(left('712.7'), lessThan(left('NIFTYBEES.NS')));
      expect(left('NIFTYBEES.NS'), lessThan(left('SIP')));
    });

    test('still name a foreign currency', () {
      expect(
        asset(_fixedDeposit, baseCurrency: 'USD'),
        'FD · 7.25% p.a. · +₹37,248  ·  INR',
      );
      expect(liability(baseCurrency: 'USD'), '138 months left  ·  INR');
    });
  });

  group('Editors', () {
    /// Editors value a holding today, so these schedules ended long ago.
    HoldingSchedule ended(HoldingSchedule schedule) =>
        HoldingSchedule.tryFromJsonString(
          schedule.toJsonString().replaceAll('"202', '"201'),
        )!;

    Future<void> open(
      WidgetTester tester, {
      AssetEntity? asset,
      LiabilityEntity? liability,
    }) async {
      _useScreen(tester, const Size(800, 1400));
      container.assets.rows = <AssetEntity>[?asset];
      container.liabilities.rows = <LiabilityEntity>[?liability];
      await tester.pumpWidget(
        AppScope(
          key: UniqueKey(),
          container: container,
          child: _app(
            asset != null
                ? AssetEditScreen(portfolioId: 1, assetId: asset.id)
                : LiabilityEditScreen(
                    portfolioId: 1,
                    liabilityId: liability!.id,
                  ),
            page: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('name the amount behind a deposit schedule', (
      WidgetTester tester,
    ) async {
      await open(
        tester,
        asset: _fixedDeposit.copyWith(schedule: ended(_fixedDeposit.schedule!)),
      );
      expect(find.text('Deposit amount'), findsOne);
      expect(
        find.text('The amount you deposited. Interest is added automatically.'),
        findsOne,
      );
      expect(find.text('₹500,000 + ₹77,270 interest'), findsOne);

      await open(
        tester,
        asset: _recurringDeposit.copyWith(
          schedule: ended(_recurringDeposit.schedule!),
        ),
      );
      expect(find.text('Installment'), findsOne);
      expect(
        find.text(
          'The amount you pay each time. Today’s value is shown below.',
        ),
        findsOne,
      );
      expect(find.text('₹360,000 + ₹39,492 interest'), findsOne);
    });

    testWidgets('say which installments the units of a SIP include', (
      WidgetTester tester,
    ) async {
      const String before =
          'Units from before this SIP. Use 0 if you had none.';
      final HoldingSchedule schedule = ended(_completedSip.schedule!);

      await open(tester, asset: _completedSip.copyWith(schedule: schedule));
      expect(find.text('Existing units'), findsOne);
      expect(find.text(before), findsOne);
      expect(find.text('712.7 × ₹275.00'), findsOne);

      await open(
        tester,
        asset: _completedSip.copyWith(
          schedule: schedule.copyWith(reconciledDate: '2016-08-31'),
        ),
      );
      expect(find.text('Existing units'), findsOne);
      expect(
        find.text('Includes SIP installments up to Aug 31, 2016.'),
        findsOne,
      );

      await open(
        tester,
        asset: _completedSip.copyWith(
          schedule: schedule.copyWith(reconciledDate: '2016-04-04'),
        ),
      );
      expect(
        find.text(before),
        findsOne,
        reason: 'the units were corrected before the first installment',
      );

      final HoldingSchedule listed = schedule.copyWith(
        listedThrough: '2016-08-31',
      );
      await open(tester, asset: _completedSip.copyWith(schedule: listed));
      expect(find.text(before), findsOne);

      await open(
        tester,
        asset: _completedSip.copyWith(
          schedule: listed.copyWith(sipLots: listed.sipLots.sublist(1)),
        ),
      );
      expect(
        find.text(
          'Units from before the oldest listed installment. '
          'Use 0 if you had none.',
        ),
        findsOne,
        reason: 'the first installment is not on the list',
      );
    });

    testWidgets('ask what was owed on the day a loan schedule starts', (
      WidgetTester tester,
    ) async {
      final DateTime now = DateTime.now();
      final String start = formatIsoDate(
        addCalendarMonths(DateTime.utc(now.year, now.month, now.day), -6),
      );
      await open(tester, liability: _loanFrom(start));
      expect(find.text('Outstanding principal'), findsOne);
      expect(
        find.text(
          'What you owed on ${scheduleDate(start, const Locale('en'))}. '
          'Today’s balance is shown below.',
        ),
        findsOne,
      );
      expect(find.text('₹81,600 principal repaid'), findsOne);

      await open(tester, liability: _loanFrom('2000-06-05'));
      expect(
        find.text('Paid off'),
        findsNWidgets(2),
        reason: 'the tile and the footer agree',
      );
    });

    testWidgets('show the amount being typed on a phone held sideways', (
      WidgetTester tester,
    ) async {
      for (final (AssetEntity? asset, LiabilityEntity? liability, String label)
          in <(AssetEntity?, LiabilityEntity?, String)>[
            (_fixedDeposit, null, 'Deposit amount'),
            (null, _loan, 'Outstanding principal'),
          ]) {
        await open(tester, asset: asset, liability: liability);
        _useScreen(tester, const Size(792, 360));
        tester.view.padding = const FakeViewPadding(top: 31, right: 44);
        await tester.pumpAndSettle();
        final Finder amount = find.descendant(
          of: find.widgetWithText(LabeledTextField, label),
          matching: find.byType(TextField),
        );
        await tester.scrollUntilVisible(
          amount,
          50,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(amount);
        await tester.pumpAndSettle();
        expect(tester.getRect(amount).right, lessThan(792 - 44));

        await tester.tap(amount);
        tester.view.viewInsets = const FakeViewPadding(bottom: 200);
        await tester.pumpAndSettle();
        final Finder input = find.descendant(
          of: amount,
          matching: find.byType(EditableText),
        );
        final Rect box = tester.getRect(input);
        expect(input.hitTestable(), findsOne);
        expect(
          box.top,
          greaterThanOrEqualTo(tester.getRect(find.byType(AppBar)).bottom),
        );
        expect(box.bottom, lessThanOrEqualTo(360 - 200));
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
      }
    });

    testWidgets('only call an amount wrong, not one that is missing', (
      WidgetTester tester,
    ) async {
      final DateTime now = DateTime.now();
      await open(
        tester,
        liability: _loanFrom(
          formatIsoDate(DateTime.utc(now.year, now.month, now.day)),
        ),
      );
      Color colorInTile(String text) => tester
          .widget<Text>(
            find.descendant(
              of: find.byType(ScheduleEntryTile),
              matching: find.text(text),
            ),
          )
          .style!
          .color!;
      final ColorScheme colors = Theme.of(
        tester.element(find.byType(ScheduleEntryTile)),
      ).colorScheme;
      final Finder amount = find.byType(TextField).first;

      await tester.enterText(amount, '');
      await tester.pumpAndSettle();
      expect(
        colorInTile('Complete the required fields with valid values.'),
        isNot(colors.error),
      );

      await tester.enterText(amount, '99000000');
      await tester.pumpAndSettle();
      expect(
        colorInTile('This EMI is too low to repay the loan in that time.'),
        colors.error,
      );
    });
  });

  testWidgets('large Arabic text fits a small phone everywhere', (
    WidgetTester tester,
  ) async {
    _useScreen(tester, const Size(360, 740));
    // A line that does not fit is reported as an exception by itself.
    Future<void> show(Widget page) async {
      await tester.pumpWidget(
        AppScope(
          key: UniqueKey(),
          container: container,
          child: _app(page, locale: const Locale('ar'), textScale: 1.5),
        ),
      );
      await tester.pumpAndSettle();
    }

    container.assets.rows = <AssetEntity>[
      _fixedDeposit,
      _recurringDeposit,
      _sip,
    ];
    container.liabilities.rows = <LiabilityEntity>[_loan];
    for (final DateTime day in <DateTime>[_day, DateTime(2039)]) {
      for (final AssetEntity asset in container.assets.rows) {
        await show(_details(asset: asset, asOf: day));
      }
      await show(_details(liability: _loan, asOf: day));
    }
    for (final Widget editor in <Widget>[
      for (final AssetEntity asset in container.assets.rows)
        AssetEditScreen(portfolioId: 1, assetId: asset.id),
      LiabilityEditScreen(portfolioId: 1, liabilityId: _loan.id),
    ]) {
      await show(editor);
      await tester.scrollUntilVisible(
        find.byType(ScheduleEntryTile),
        200,
        scrollable: find.byType(Scrollable).first,
      );
    }

    await show(
      Builder(
        builder: (BuildContext context) => TextButton(
          onPressed: () =>
              showCorrectUnitsDialog(context, asset: _sip, asOf: _day),
          child: const Text('Open'),
        ),
      ),
    );
    await tap(tester, find.text('Open'));
    expect(find.byType(AlertDialog), findsOne);
  });
}
