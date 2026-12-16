import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:okanzo/data/local/dao/portfolio_snapshot_dao.dart';
import 'package:okanzo/data/local/entity/asset_entity.dart';
import 'package:okanzo/data/local/entity/liability_entity.dart';
import 'package:okanzo/data/local/entity/portfolio_snapshot_entity.dart';
import 'package:okanzo/di/app_container.dart';
import 'package:okanzo/domain/model/app_language.dart';
import 'package:okanzo/domain/model/app_theme.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/domain/model/liability_type.dart';
import 'package:okanzo/domain/model/release_notes.dart';
import 'package:okanzo/domain/model/snapshot_cadence.dart';
import 'package:okanzo/domain/model/theme_mode.dart';
import 'package:okanzo/main.dart' as app;
import 'package:okanzo/ui/home/home_screen.dart';
import 'package:okanzo/ui/home/net_worth_card.dart';
import 'package:okanzo/util/screenshot_protection.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' show getDatabasesPath;

import 'helpers/device_test_cleanup.dart';

Future<void> _waitUntil(
  WidgetTester tester,
  bool Function() condition,
  String description,
) async {
  final Stopwatch watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed >= const Duration(seconds: 45)) {
      fail('Timed out waiting for $description');
    }
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull, reason: description);
  }
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull, reason: description);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _capture(
  WidgetTester tester,
  Directory evidenceDir,
  String name,
) async {
  await tester.pumpAndSettle();
  final RenderRepaintBoundary boundary = tester.renderObject(
    find.byKey(const ValueKey<String>('history-evidence')),
  );
  final ui.Image image = await boundary.toImage(pixelRatio: 2.0);
  try {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData != null) {
      await File(path.join(evidenceDir.path, '$name.png'))
          .writeAsBytes(byteData.buffer.asUint8List(), flush: true);
    }
  } finally {
    image.dispose();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Net worth history Option B on Home, History wording, Settings toggle and Clear saved history',
    (WidgetTester tester) async {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      const List<String> preferenceKeys = <String>[
        'last_seen_version',
        'guided_tour_seen',
        'app_lock_enabled',
        'block_screenshots',
        'hide_balances',
        'simple_net_worth',
        'net_worth_history_enabled',
        'snapshot_cadence',
        'base_currency',
        'theme_mode',
        'app_theme',
        'app_language',
      ];
      final Map<String, Object?> originalPreferences = <String, Object?>{
        for (final String key in preferenceKeys) key: prefs.get(key),
      };
      final bool originalBlockScreenshots =
          prefs.getBool('block_screenshots') ?? true;

      final String appDataRoot = path.dirname(await getDatabasesPath());
      final Directory evidenceDir = Directory(
        path.join(appDataRoot, 'history-evidence'),
      );
      if (await evidenceDir.exists()) {
        await evidenceDir.delete(recursive: true);
      }
      await evidenceDir.create(recursive: true);

      // Isolate database storage so pre-existing device portfolios and saved
      // snapshots are never modified or wiped by Clear saved history.
      final Directory isolatedDbDir = Directory(
        path.join(appDataRoot, 'history-e2e-db'),
      );

      AppContainer? container;

      try {
        if (await isolatedDbDir.exists()) {
          await isolatedDbDir.delete(recursive: true);
        }
        await isolatedDbDir.create(recursive: true);

        await prefs.setString(
          'last_seen_version',
          AppReleaseNotes.currentVersion,
        );
        await prefs.setBool('guided_tour_seen', true);
        await prefs.setBool('app_lock_enabled', false);
        await prefs.setBool('block_screenshots', false);
        await prefs.setBool('hide_balances', false);
        await prefs.setBool('simple_net_worth', true);
        await prefs.setBool('net_worth_history_enabled', true);
        await prefs.setString(
          'snapshot_cadence',
          SnapshotCadence.daily.storageName,
        );
        await prefs.setString('base_currency', 'USD');
        await prefs.setString('theme_mode', AppThemeMode.light.storageName);
        await prefs.setString('app_theme', AppTheme.classic.storageName);
        await prefs.setString('app_language', AppLanguage.english.storageName);
        await ScreenshotProtection.setEnabled(false);

        container = await AppContainer.create(
          preferences: prefs,
          databasesDirFuture: Future<String>.value(isolatedDbDir.path),
          passphraseFuture: Future<String>.value('history-e2e-test-passphrase'),
        );
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey<String>('history-evidence'),
            child: AppScope(container: container, child: const app.OkanzoApp()),
          ),
        );
        await _waitUntil(
          tester,
          () => find.byType(HomeScreen).evaluate().isNotEmpty,
          'HomeScreen to mount',
        );

        final PortfolioSnapshotDao snapshotDao = PortfolioSnapshotDao(
          container.database,
        );

        // Start from a clean isolated snapshot table and test portfolio.
        expect(await container.snapshotRepository.hasAny(), isFalse);
        final int testPortfolioId = await container.portfolioRepository.create(
          'History E2E',
        );
        await container.settingsRepository.setSelectedPortfolioId(
          testPortfolioId,
        );
        await tester.pumpAndSettle();

        final int nowMs = DateTime.now().millisecondsSinceEpoch;
        await container.assetRepository.save(
          AssetEntity(
            portfolioId: testPortfolioId,
            type: AssetType.cash,
            name: 'Emergency Reserve',
            currency: 'USD',
            manualValue: 60000,
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
        await container.liabilityRepository.save(
          LiabilityEntity(
            portfolioId: testPortfolioId,
            type: LiabilityType.loan,
            name: 'Car Loan',
            currency: 'USD',
            amount: 15000,
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
        await container.snapshotRepository.recordForPortfolio(testPortfolioId);
        await _waitUntil(
          tester,
          () => find.text('History saved on device').evaluate().isNotEmpty,
          'Day-1 Option B row on Home',
        );

        // 1. Day-1 Home Option B row (no "Tracking started", no "Day 1" badge).
        expect(find.byType(NetWorthCard), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('net-worth-trend-strip')),
          findsOneWidget,
        );
        expect(find.text('History saved on device'), findsOneWidget);
        expect(find.text('View'), findsOneWidget);
        expect(find.textContaining('Tracking'), findsNothing);
        await _capture(tester, evidenceDir, '01-home-day1-light');

        // 2. Tap Home row -> Statistics Day-1 card uses calm History wording.
        await _tap(
          tester,
          find.byKey(const ValueKey<String>('net-worth-trend-strip')),
        );
        await _waitUntil(
          tester,
          () => find.text('Your history starts today').evaluate().isNotEmpty,
          'Statistics Day-1 history card',
        );
        expect(find.text('Net worth history'), findsOneWidget);
        expect(find.textContaining('Tracking'), findsNothing);
        await _capture(tester, evidenceDir, '02-stats-day1-light');

        // 3. Seed 3 months of historical snapshots -> verify Option B 3M row.
        final DateTime today = DateTime.now();
        final List<(int, double, double)> historyPoints =
            <(int, double, double)>[
              (85, 48000, 18000),
              (70, 50500, 17500),
              (55, 52000, 17000),
              (40, 54800, 16500),
              (25, 56500, 16000),
              (10, 58200, 15500),
            ];
        for (final (int daysAgo, double assets, double liab) in historyPoints) {
          final DateTime dt = PortfolioSnapshotEntity.addCalendarDays(
            today,
            -daysAgo,
          );
          await snapshotDao.upsert(
            PortfolioSnapshotEntity(
              portfolioId: testPortfolioId,
              snapshotDate: PortfolioSnapshotEntity.formatLocalDay(dt),
              totalAssets: assets,
              totalLiabilities: liab,
              netWorth: assets - liab,
              baseCurrency: 'USD',
              updatedAt: dt.millisecondsSinceEpoch,
            ),
          );
        }

        // Return to Home and check Option B multi-point row in Light mode.
        await _tap(tester, find.text('Home'));
        await _waitUntil(
          tester,
          () => find.text('3M history').evaluate().isNotEmpty,
          'Home Option B 3M history row',
        );
        expect(find.text('3M history'), findsOneWidget);
        expect(find.textContaining('local snapshots'), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('net-worth-trend-strip-delta')),
          findsOneWidget,
        );
        await _capture(tester, evidenceDir, '03-home-3m-light');

        // 4. Switch to Midnight Dark and capture Home & Statistics.
        await container.settingsRepository.setAppearanceMode(AppThemeMode.dark);
        await tester.pumpAndSettle();
        await _capture(tester, evidenceDir, '04-home-3m-midnight');

        await _tap(
          tester,
          find.byKey(const ValueKey<String>('net-worth-trend-strip')),
        );
        await _waitUntil(
          tester,
          () => find
              .byKey(const ValueKey<String>('trend-chart-canvas'))
              .evaluate()
              .isNotEmpty,
          'Statistics scrubbable history curve',
        );
        expect(find.text('Net worth history'), findsOneWidget);
        expect(find.text('Past 3M · 7 saved'), findsOneWidget);
        await _capture(tester, evidenceDir, '05-stats-3m-midnight');

        // 5. Switch back to Light, open Settings -> Data.
        await container.settingsRepository.setAppearanceMode(
          AppThemeMode.light,
        );
        await tester.pumpAndSettle();
        await _tap(tester, find.byTooltip('Settings'));
        await _waitUntil(
          tester,
          () => find.text('Data').evaluate().isNotEmpty,
          'Settings hub',
        );
        expect(find.text('History, rates, export & import'), findsOneWidget);
        await _tap(tester, find.text('Data'));
        await _waitUntil(
          tester,
          () => find
              .byKey(const ValueKey<String>('settings-clear-history-row'))
              .evaluate()
              .isNotEmpty,
          'Settings Data screen with Clear saved history row',
        );
        expect(find.text('Net worth history'), findsOneWidget);
        expect(find.text('History frequency'), findsOneWidget);
        expect(find.text('Clear saved history'), findsOneWidget);
        await _capture(tester, evidenceDir, '06-settings-data-on');

        // 6. Tap Clear saved history -> verify confirmation dialog, then cancel.
        await _tap(
          tester,
          find.byKey(const ValueKey<String>('settings-clear-history-row')),
        );
        await _waitUntil(
          tester,
          () => find.text('Clear saved history?').evaluate().isNotEmpty,
          'Clear saved history confirmation dialog',
        );
        await _capture(tester, evidenceDir, '07-settings-clear-dialog');
        await _tap(tester, find.text('Keep history'));
        expect(await container.snapshotRepository.hasAny(), isTrue);

        // 7. Toggle Net worth history OFF -> frequency hides, Clear stays visible.
        await _tap(
          tester,
          find.byKey(
            const ValueKey<String>('settings-net-worth-history-switch'),
          ),
        );
        await _waitUntil(
          tester,
          () => find
              .byKey(
                const ValueKey<String>('settings-snapshot-cadence-segmented'),
              )
              .evaluate()
              .isEmpty,
          'History frequency to hide when toggled off',
        );
        expect(
          find.byKey(const ValueKey<String>('settings-clear-history-row')),
          findsOneWidget,
        );
        await _capture(tester, evidenceDir, '08-settings-data-off');

        // Settings Hub displays "Off" summary.
        await _tap(tester, find.byTooltip('Back'));
        expect(find.text('Off'), findsOneWidget);

        // Close Settings -> Statistics hides NetWorthTrendCard, keeps Overview donut.
        await _tap(tester, find.byTooltip('Back'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('net-worth-trend-card')),
          findsNothing,
        );
        expect(find.text('Overview'), findsOneWidget);
        await _capture(tester, evidenceDir, '09-stats-history-off');

        // Home hides Option B sparkline strip cleanly when History is OFF.
        await _tap(tester, find.text('Home'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('net-worth-trend-strip')),
          findsNothing,
        );
        await _capture(tester, evidenceDir, '10-home-history-off');

        // 8. Re-open Settings -> Data and confirm Clear saved history.
        await _tap(tester, find.byTooltip('Settings'));
        await _tap(tester, find.text('Data'));
        await _tap(
          tester,
          find.byKey(const ValueKey<String>('settings-clear-history-row')),
        );
        await _tap(tester, find.text('Clear history'));
        await _waitUntil(
          tester,
          () => find
              .byKey(const ValueKey<String>('settings-clear-history-row'))
              .evaluate()
              .isEmpty,
          'Clear saved history row to vanish after clearing',
        );
        expect(await container.snapshotRepository.hasAny(), isFalse);
        expect(
          await container.assetRepository.getForPortfolio(testPortfolioId),
          hasLength(1),
        );
      } finally {
        await runDeviceTestCleanup(<DeviceTestCleanupStep>[
          (
            'restore native screenshot protection',
            () => ScreenshotProtection.setEnabled(originalBlockScreenshots),
          ),
          for (final MapEntry<String, Object?> entry
              in originalPreferences.entries)
            (
              'restore ${entry.key}',
              () => restoreDeviceTestPreference(prefs, entry.key, entry.value),
            ),
          (
            'unmount test widgets',
            () => tester.pumpWidget(const SizedBox.shrink()),
          ),
          (
            'settle test widgets',
            () async {
              await tester.pumpAndSettle();
            },
          ),
          if (container case final AppContainer activeContainer) ...<
            DeviceTestCleanupStep
          >[
            ('dispose settings', activeContainer.settingsRepository.dispose),
            ('close isolated database', activeContainer.database.close),
          ],
          (
            'delete isolated test database directory',
            () async {
              if (await isolatedDbDir.exists()) {
                await isolatedDbDir.delete(recursive: true);
              }
            },
          ),
        ]);
      }
    },
  );
}
