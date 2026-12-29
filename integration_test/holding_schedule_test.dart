import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:okanzo/data/local/dao/portfolio_dao.dart';
import 'package:okanzo/data/local/entity/asset_entity.dart';
import 'package:okanzo/data/local/entity/liability_entity.dart';
import 'package:okanzo/di/app_container.dart';
import 'package:okanzo/domain/model/app_language.dart';
import 'package:okanzo/domain/model/app_theme.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/domain/model/holding_schedule.dart';
import 'package:okanzo/domain/model/release_notes.dart';
import 'package:okanzo/domain/model/theme_mode.dart';
import 'package:okanzo/main.dart' as app;
import 'package:okanzo/ui/components/form_components.dart';
import 'package:okanzo/ui/schedule/schedule_copy.dart';
import 'package:okanzo/ui/schedule/schedule_figures.dart';
import 'package:okanzo/util/currency_util.dart';
import 'package:okanzo/util/screenshot_protection.dart';

import 'helpers/device_test_cleanup.dart';

const String _deposit = 'HDFC Term FD';
const String _sip = 'Nifty 50 BeES SIP';
const String _fund = 'Junior BeES';
const String _loan = 'Home Loan EMI';

Finder _key(String value) => find.byKey(ValueKey<String>(value));

Finder _field(String label) => find.byWidgetPredicate(
  (Widget widget) => widget is LabeledTextField && widget.label == label,
);

final Finder _apply = _key('apply-schedule-button');

/// A page builds only what is near, so this scrolls down until [finder] is there.
Future<void> _scrollTo(
  WidgetTester tester,
  Finder finder, {
  Finder? list,
}) async {
  if (finder.evaluate().isNotEmpty) return;
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: list ?? find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

/// Saving takes real time on a device, and nothing has to move meanwhile.
Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (int i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(finder, findsOneWidget);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await _waitFor(tester, finder);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _enter(WidgetTester tester, String label, String value) async {
  final Finder field = _field(label);
  await _scrollTo(tester, field);
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  final Finder input = find.descendant(
    of: field,
    matching: find.byType(TextField),
  );
  // On a device, entering text does not focus the same field a second time.
  await tester.tap(input);
  await tester.enterText(input, value);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  expect(_typed(tester, label), value);
}

String _typed(WidgetTester tester, String label) => tester
    .widget<EditableText>(
      find.descendant(of: _field(label), matching: find.byType(EditableText)),
    )
    .controller
    .text;

Future<void> _pickDate(WidgetTester tester, String label, DateTime date) async {
  await _tap(
    tester,
    find.byWidgetPredicate(
      (Widget widget) => widget is PickerField && widget.label == label,
    ),
  );
  await _tap(tester, find.byTooltip('Switch to input'));
  final Finder input = find.descendant(
    of: find.byType(DatePickerDialog),
    matching: find.byType(TextField),
  );
  await tester.enterText(
    input,
    MaterialLocalizations.of(tester.element(input)).formatCompactDate(date),
  );
  await _tap(tester, find.text('OK'));
}

/// Opens the Builder Sheet from an editor.
Future<void> _openSheet(WidgetTester tester, String title) async {
  final Finder tile = _key('schedule-entry-tile');
  await _scrollTo(tester, tile);
  await _tap(tester, tile);
  expect(find.text(title), findsOneWidget);
}

/// The facts below the inputs of the sheet or on the details card, by label.
Map<String, String> _figures(WidgetTester tester) => <String, String>{
  for (final ScheduleFigure figure
      in tester
          .widget<ScheduleFigures>(
            find.byType(ScheduleFigures, skipOffstage: false),
          )
          .figures)
    figure.label: figure.value,
};

String _rupees(double amount) => CurrencyUtil.format(amount, 'INR');

String _shown(DateTime date) =>
    scheduleDate(formatIsoDate(date), const Locale('en'));

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'deposit, SIP and loan schedules keep the money right on real storage',
    (WidgetTester tester) async {
      late AppContainer container;
      late int portfolioId;
      int? fixtureId;

      final DateTime now = DateTime.now();
      final DateTime today = DateTime.utc(now.year, now.month, now.day);

      // Every month has this day and it is never today, so whenever this runs
      // three installments are past. All have their closing price, which leaves
      // nothing to look up online.
      final DateTime sipDay = DateTime.utc(
        today.year,
        today.month,
        today.day == 5 ? 6 : 5,
      );
      final DateTime latestSip = sipDay.isBefore(today)
          ? sipDay
          : addCalendarMonths(sipDay, -1);
      SipLot bought(int monthsBefore, double price) {
        final String date = formatIsoDate(
          addCalendarMonths(latestSip, -monthsBefore),
        );
        return SipLot(
          date: date,
          investedAmount: 10000,
          executionPrice: price,
          units: 10000 / price,
          priceDate: date,
        );
      }

      final List<SipLot> paid = <SipLot>[
        bought(2, 200),
        bought(1, 250),
        bought(0, 260),
      ];

      await tester.runAsync(() async {
        container = await AppContainer.create();
        final previous = container.settingsRepository.current;
        addTearDown(
          () => runDeviceTestCleanup(<DeviceTestCleanupStep>[
            (
              'restore screenshot protection',
              () => ScreenshotProtection.setEnabled(previous.blockScreenshots),
            ),
            (
              'restore appearance mode',
              () => container.settingsRepository.setAppearanceMode(
                previous.appearanceMode,
              ),
            ),
            (
              'restore theme style',
              () => container.settingsRepository.setAppTheme(previous.appTheme),
            ),
            (
              'restore language',
              () => container.settingsRepository.setLanguage(previous.language),
            ),
            (
              'restore hidden balances',
              () => container.settingsRepository.setHideBalances(
                previous.hideBalances,
              ),
            ),
            (
              'restore base currency',
              () => container.settingsRepository.setBaseCurrency(
                previous.baseCurrency,
              ),
            ),
            (
              'restore selected portfolio',
              () => container.settingsRepository.setSelectedPortfolioId(
                previous.selectedPortfolioId,
              ),
            ),
            (
              'unmount widgets',
              () => tester.pumpWidget(const SizedBox.shrink()),
            ),
            ('settle widgets', () async => tester.pumpAndSettle()),
            if (fixtureId case final int id)
              (
                'delete schedule test portfolio',
                () async {
                  if (await container.portfolioRepository.getById(id) != null) {
                    expect(
                      await container.portfolioRepository.delete(id),
                      PortfolioDeleteResult.deleted,
                    );
                  }
                },
              ),
            ('dispose settings', container.settingsRepository.dispose),
            ('close database', container.database.close),
          ]),
        );

        await container.settingsRepository.setBaseCurrency('INR');
        await container.settingsRepository.setLanguage(AppLanguage.english);
        await container.settingsRepository.setHideBalances(false);
        await container.settingsRepository.setAppTheme(AppTheme.classic);
        await container.settingsRepository.setAppearanceMode(AppThemeMode.dark);
        await container.settingsRepository.setLastSeenVersion(
          AppReleaseNotes.currentVersion,
        );
        await ScreenshotProtection.setEnabled(false);
        await container.portfolioRepository.ensureDefaultPortfolio();
        portfolioId = await container.portfolioRepository.create(
          'Schedule demo ${DateTime.now().microsecondsSinceEpoch}',
        );
        fixtureId = portfolioId;
        await container.settingsRepository.setSelectedPortfolioId(portfolioId);

        await container.assetRepository.save(
          AssetEntity(
            portfolioId: portfolioId,
            type: AssetType.mutualFund,
            name: _fund,
            currency: 'INR',
            symbol: 'JUNIORBEES.NS',
            quantity: 50,
            lastPrice: 700,
            lastPriceTimestamp: now.millisecondsSinceEpoch,
            createdAt: now.millisecondsSinceEpoch,
            updatedAt: now.millisecondsSinceEpoch,
          ),
        );
        await container.assetRepository.save(
          AssetEntity(
            portfolioId: portfolioId,
            type: AssetType.mutualFund,
            name: _sip,
            currency: 'INR',
            symbol: 'NIFTYBEES.NS',
            quantity: 100,
            lastPrice: 280,
            lastPriceTimestamp: now.millisecondsSinceEpoch,
            schedule: HoldingSchedule(
              type: ScheduleType.sip,
              startDate: paid.first.date,
              contributionAmount: 10000,
              sipLots: paid,
            ),
            createdAt: now.millisecondsSinceEpoch,
            updatedAt: now.millisecondsSinceEpoch,
          ),
        );
      });

      Future<AssetEntity> storedAsset(String name) async =>
          (await tester.runAsync(
            () => container.assetRepository.getForPortfolio(portfolioId),
          ))!.singleWhere((AssetEntity asset) => asset.name == name);

      final GlobalKey captureKey = GlobalKey();
      Future<void> saveShot(String filename) async {
        await tester.pumpAndSettle();
        final RenderRepaintBoundary boundary =
            captureKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final ui.Image image = await boundary.toImage(pixelRatio: 2.0);
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          if (bytes != null) {
            final File file = File('${Directory.systemTemp.path}/$filename');
            await file.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
          }
        } finally {
          image.dispose();
        }
      }

      /// Opens the details of a holding from its row on Home.
      Future<void> openDetails(String category, String name) async {
        if (find.text(name).evaluate().isEmpty) {
          await _tap(tester, find.text(category));
        }
        await _tap(tester, find.text(name));
        expect(find.text('Edit asset'), findsOneWidget);
      }

      Future<void> save(String action) async {
        await _tap(tester, find.text(action));
        await _tap(tester, _key('back-to-portfolio'));
      }

      await tester.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: AppScope(container: container, child: const app.OkanzoApp()),
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 2));

      // 1. Add a Fixed Deposit made a year ago. The sheet invents no numbers.
      final DateTime depositDay = addCalendarMonths(today, -12);
      await _tap(tester, _key('add-holding'));
      await _tap(tester, find.text('An asset'));
      await _tap(tester, find.text('Stock'));
      await _scrollTo(
        tester,
        find.text('Bank / deposit'),
        list: find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(Scrollable),
            )
            .last,
      );
      await _tap(tester, find.text('Bank / deposit'));
      await _enter(tester, 'Name', _deposit);
      await _openSheet(tester, 'Deposit schedule');
      for (final String label in <String>[
        'Deposit amount',
        'Interest (% p.a.)',
        'Duration (optional)',
      ]) {
        expect(_typed(tester, label), isEmpty, reason: label);
      }
      expect(tester.widget<FilledButton>(_apply).onPressed, isNull);
      await _enter(tester, 'Deposit amount', '500000');
      await _pickDate(tester, 'Deposit date', depositDay);
      await _enter(tester, 'Interest (% p.a.)', '7.25');
      await _enter(tester, 'Duration (optional)', '24');
      // What a bank prints for 24 months at 7.25%, compounded quarterly.
      final String atMaturity = _rupees(577269.77);
      expect(_figures(tester)['At maturity'], atMaturity);
      await saveShot('schedule_deposit_sheet.png');
      await _tap(tester, _apply);
      expect(_typed(tester, 'Deposit amount'), '500000');
      await save('Save asset');

      final AssetEntity deposit = await storedAsset(_deposit);
      expect(deposit.manualValue, 500000);
      expect(
        deposit.schedule,
        HoldingSchedule(
          type: ScheduleType.fixedDeposit,
          startDate: formatIsoDate(depositDay),
          annualRatePercent: 7.25,
          durationValue: 24,
        ),
      );
      final double reached = deposit.value;
      expect(reached, greaterThan(500000));
      final String interest = '+${_rupees(reached - 500000)}';
      await openDetails('Bank / deposit', _deposit);
      expect(
        tester.widget<Text>(_key('holding-glance-headline-value')).data,
        _rupees(reached),
      );
      expect(_figures(tester), <String, String>{
        'Deposit amount': _rupees(500000),
        'Interest so far': interest,
        'At maturity': atMaturity,
      });
      await saveShot('schedule_deposit_details.png');
      await _tap(tester, _key('close-holding-details'));
      expect(find.text('FD · 7.25% p.a. · $interest'), findsOneWidget);

      // 2. Raise the SIP. What was paid before stays as it was.
      await openDetails('Mutual fund / ETF', _sip);
      expect(_figures(tester)['Invested'], _rupees(30000));
      await _tap(tester, find.text('Edit asset'));
      await _openSheet(tester, 'SIP schedule');
      expect(_typed(tester, 'SIP amount'), '10000');
      await _enter(tester, 'SIP amount', '15000');
      expect(find.text(_rupees(10000)), findsNWidgets(3));
      expect(_figures(tester)['Invested'], _rupees(30000));
      await saveShot('schedule_sip_new_amount.png');
      await _tap(tester, _apply);
      await save('Save asset');

      final AssetEntity raised = await storedAsset(_sip);
      expect(raised.quantity, 100);
      expect(raised.schedule!.contributionAmount, 15000);
      expect(raised.schedule!.sipLots, paid);

      // 3. Correct its units. Only the next installment is left to show, but
      // the past ones stay on record.
      await openDetails('Mutual fund / ETF', _sip);
      await _tap(tester, _key('correct-units-button'));
      expect(find.text('SIP units (3)'), findsOneWidget);
      await _enter(tester, 'Total units held', '230.5');
      await _tap(tester, _key('confirm-correct-units'));
      await _waitFor(tester, find.text('Updated $_sip to 230.5 units.'));
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first))
          .clearSnackBars();
      await tester.pumpAndSettle();

      final AssetEntity corrected = await storedAsset(_sip);
      expect(corrected.quantity, 230.5);
      expect(corrected.schedule!.reconciledDate, formatIsoDate(today));
      expect(corrected.schedule!.sipLots, paid);
      await openDetails('Mutual fund / ETF', _sip);
      expect(_figures(tester), <String, String>{
        'Next SIP': _shown(addCalendarMonths(latestSip, 1)),
      });
      await saveShot('schedule_sip_corrected.png');

      // 4. List them instead. One had paid only half, which bought at the price
      // of its own day. The units from before the SIP have to be given again.
      await _tap(tester, find.text('Edit asset'));
      await _openSheet(tester, 'SIP schedule');
      expect(_typed(tester, 'Total units held'), '230.5');
      await _tap(tester, find.text('Each installment'));
      expect(tester.widget<FilledButton>(_apply).onPressed, isNull);
      await _enter(tester, 'Existing units', '100');
      await _tap(tester, _key('installment-${paid[1].date}'));
      await _tap(tester, find.text('Remove'));
      expect(_figures(tester)['Invested'], _rupees(20000));
      await _tap(tester, find.text('Add installment'));
      await _enter(tester, 'Amount', '5000');
      await _pickDate(tester, 'Date', parseIsoDate(paid[1].date)!);
      await saveShot('schedule_sip_installment.png');
      await _tap(tester, find.text('Save'));
      expect(
        find.text('20 units at ${CurrencyUtil.formatRate(250, 'INR')}'),
        findsOneWidget,
      );
      expect(_figures(tester)['Invested'], _rupees(25000));
      await saveShot('schedule_sip_installments.png');
      await _tap(tester, _apply);
      await save('Save asset');

      final AssetEntity listed = await storedAsset(_sip);
      expect(listed.quantity, 100);
      expect(listed.schedule!.reconciledDate, isNull);
      expect(listed.schedule!.listedThrough, formatIsoDate(today));
      expect(listed.schedule!.sipLots, <SipLot>[
        paid[0],
        paid[1].withAmount(5000),
        paid[2],
      ]);

      // 5. Set up a SIP for a fund that is held already. It began in the past,
      // so nothing is saved before the user has said what they hold by now.
      await openDetails('Mutual fund / ETF', _fund);
      await _tap(tester, find.text('Edit asset'));
      await _openSheet(tester, 'SIP schedule');
      await _enter(tester, 'SIP amount', '7000');
      expect(find.text('Units held so far'), findsNothing);
      await _pickDate(tester, 'SIP start date', parseIsoDate(paid.first.date)!);
      expect(find.text('Units held so far'), findsOneWidget);
      expect(_typed(tester, 'Total units held'), '50');
      await _enter(tester, 'Total units held', '');
      expect(tester.widget<FilledButton>(_apply).onPressed, isNull);
      await _enter(tester, 'Total units held', '62.5');
      await saveShot('schedule_sip_total.png');
      await _tap(tester, _apply);
      await save('Save asset');

      final AssetEntity started = await storedAsset(_fund);
      expect(started.quantity, 62.5);
      expect(started.value, 62.5 * 700);
      expect(started.schedule!.contributionAmount, 7000);
      expect(started.schedule!.reconciledDate, formatIsoDate(today));

      // 6. Add a loan with an EMI.
      await _tap(tester, _key('add-holding'));
      await _tap(tester, find.text('A liability'));
      await _enter(tester, 'Name', _loan);
      await _openSheet(tester, 'EMI repayment schedule');
      await _enter(tester, 'Outstanding principal', '1200000');
      await _enter(tester, 'Monthly EMI', '15000');
      await _enter(tester, 'Time left', '120');
      expect(_figures(tester)['Next EMI'], _shown(addCalendarMonths(today, 1)));
      await saveShot('schedule_loan_sheet.png');
      await _tap(tester, _apply);
      expect(_typed(tester, 'Outstanding principal'), '1200000');
      await save('Save liability');

      final LiabilityEntity loan = (await tester.runAsync(
        () => container.liabilityRepository.getForPortfolio(portfolioId),
      ))!.single;
      expect(loan.name, _loan);
      expect(loan.amount, 1200000);
      expect(
        loan.schedule,
        HoldingSchedule(
          type: ScheduleType.loanEmi,
          startDate: formatIsoDate(today),
          durationValue: 120,
          emiAmount: 15000,
        ),
      );
      await _tap(tester, find.text('Loan'));
      expect(find.text('120 months left'), findsOneWidget);
      await saveShot('schedule_home_loan.png');

      // 7. Stop the deposit. It is worth what it had reached, not what was paid.
      await _tap(
        tester,
        find.descendant(
          of: _key('home-section-toggle'),
          matching: find.text('Assets'),
        ),
      );
      await openDetails('Bank / deposit', _deposit);
      await _tap(tester, find.text('Edit asset'));
      await _openSheet(tester, 'Deposit schedule');
      await _tap(tester, find.text('Stop schedule, keep today’s value'));
      expect(double.parse(_typed(tester, 'Value')), closeTo(reached, 0.005));
      await saveShot('schedule_deposit_stopped.png');
      await save('Save asset');

      final AssetEntity stopped = await storedAsset(_deposit);
      expect(stopped.schedule, isNull);
      expect(stopped.manualValue, closeTo(reached, 0.005));
      await _waitFor(tester, find.text(_rupees(reached)).first);
      expect(find.textContaining('FD · '), findsNothing);
    },
  );
}
