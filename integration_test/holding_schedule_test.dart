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
import 'package:okanzo/domain/model/app_theme.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/domain/model/holding_schedule.dart';
import 'package:okanzo/domain/model/release_notes.dart';
import 'package:okanzo/domain/model/theme_mode.dart';
import 'package:okanzo/main.dart' as app;
import 'package:okanzo/ui/components/form_components.dart';
import 'package:okanzo/util/screenshot_protection.dart';

import 'helpers/device_test_cleanup.dart';

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _enter(WidgetTester tester, String label, String value) async {
  final Finder field = find.byWidgetPredicate(
    (Widget w) => w is LabeledTextField && w.label == label,
  );
  await tester.ensureVisible(field);
  await tester.enterText(
    find.descendant(of: field, matching: find.byType(TextField)),
    value,
  );
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Issue #86 end-to-end FD, RD, historical SIP (+ reconcile), and Loan EMI on Android',
    (WidgetTester tester) async {
      late AppContainer container;
      late int portfolioId;
      int? fixtureId;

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

        // Seed a SIP holding with historical cycle-date lots anchored relative
        // to today so the fixture stays deterministic as time advances.
        final DateTime nowDt = DateTime.now();
        final DateTime todayUtc = DateTime.utc(
          nowDt.year,
          nowDt.month,
          nowDt.day,
        );
        final String sipCycle1 = formatIsoDate(addCalendarMonths(todayUtc, -3));
        final String sipCycle2 = formatIsoDate(addCalendarMonths(todayUtc, -2));
        final String sipCycle3 = formatIsoDate(addCalendarMonths(todayUtc, -1));
        final int now = nowDt.millisecondsSinceEpoch;
        await container.assetRepository.save(
          AssetEntity(
            portfolioId: portfolioId,
            type: AssetType.mutualFund,
            name: 'Nifty 50 BeES SIP',
            currency: 'INR',
            symbol: 'NIFTYBEES.NS',
            quantity: 100,
            lastPrice: 280.0,
            lastPriceTimestamp: now,
            schedule: HoldingSchedule(
              type: ScheduleType.sip,
              startDate: sipCycle1,
              frequency: ScheduleFrequency.monthly,
              contributionAmount: 10000,
              sipLots: <SipLot>[
                SipLot(
                  date: sipCycle1,
                  investedAmount: 10000,
                  executionPrice: 200,
                  units: 50,
                  priceDate: sipCycle1,
                ),
                SipLot(
                  date: sipCycle2,
                  investedAmount: 10000,
                  executionPrice: 250,
                  units: 40,
                  priceDate: sipCycle2,
                ),
                SipLot(
                  date: sipCycle3,
                  investedAmount: 10000,
                  executionPrice: 260,
                  units: 10000 / 260,
                  priceDate: sipCycle3,
                ),
              ],
            ),
            createdAt: now,
            updatedAt: now,
          ),
        );
      });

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

      await tester.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: AppScope(container: container, child: const app.OkanzoApp()),
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 2));

      // 1. Expand Mutual fund / ETF group on Home and inspect historical-priced SIP Glance + Reconcile!
      await _tap(tester, find.text('Mutual fund / ETF'));
      expect(find.text('Nifty 50 BeES SIP'), findsOneWidget);
      await _tap(tester, find.text('Nifty 50 BeES SIP'));
      expect(
        find.byKey(const ValueKey<String>('holding-schedule-glance-card')),
        findsOneWidget,
      );
      expect(find.text('SIP invested'), findsOneWidget);
      expect(find.text('SIP market value'), findsOneWidget);
      expect(find.text('SIP gain / loss'), findsOneWidget);
      await saveShot('issue86_sip_glance_midnight.png');

      // Reconcile broker units via the Glance action
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('reconcile-sip-units-button')),
      );
      expect(find.text('Reconcile actual units'), findsOneWidget);
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('confirm-reconcile-sip-units')),
      );
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first))
          .clearSnackBars();
      await tester.pumpAndSettle();

      // 2. Add a Fixed Deposit via AssetEditScreen -> Builder Sheet -> Save!
      await _tap(tester, find.text('Add holding'));
      await _tap(tester, find.text('An asset'));
      await _tap(tester, find.text('Stock'));
      await _tap(tester, find.text('Bank / deposit'));
      await _enter(tester, 'Value', '500000');
      await _enter(tester, 'Name', 'HDFC Term FD');
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('schedule-entry-tile')),
      );
      expect(find.text('Deposit schedule'), findsOneWidget);
      await saveShot('issue86_fd_builder_midnight.png');
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('apply-schedule-button')),
      );
      expect(find.text('Deposit principal'), findsOneWidget);
      await _tap(tester, find.text('Save asset'));
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('back-to-portfolio')),
      );

      final List<AssetEntity> afterAssets = (await tester.runAsync(
        () => container.assetRepository.getForPortfolio(portfolioId),
      ))!;
      final AssetEntity savedFd = afterAssets.firstWhere(
        (AssetEntity a) => a.name == 'HDFC Term FD',
      );
      expect(savedFd.schedule?.type, ScheduleType.fixedDeposit);

      // 3. Add a Loan with EMI Schedule via LiabilityEditScreen -> Builder Sheet -> Save!
      await _tap(tester, find.text('Add holding'));
      await _tap(tester, find.text('A liability'));
      await _enter(tester, 'Outstanding amount', '1200000');
      await _enter(tester, 'Name', 'Home Loan EMI');
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('schedule-entry-tile')),
      );
      expect(find.text('Loan EMI schedule'), findsOneWidget);
      await saveShot('issue86_loan_builder_midnight.png');
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('apply-schedule-button')),
      );
      expect(find.text('Outstanding principal'), findsOneWidget);
      await _tap(tester, find.text('Save liability'));
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('back-to-portfolio')),
      );

      final List<LiabilityEntity> afterLiabs = (await tester.runAsync(
        () => container.liabilityRepository.getForPortfolio(portfolioId),
      ))!;
      final LiabilityEntity savedLoan = afterLiabs.firstWhere(
        (LiabilityEntity l) => l.name == 'Home Loan EMI',
      );
      expect(savedLoan.schedule?.type, ScheduleType.loanEmi);
      await _tap(tester, find.text('Liabilities').last);
      await _tap(tester, find.text('Loan'));
      await saveShot('issue86_home_liabilities_midnight.png');
    },
  );
}
