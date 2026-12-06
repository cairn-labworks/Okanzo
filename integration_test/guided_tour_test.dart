import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:okanzo/data/repository/settings_repository.dart';
import 'package:okanzo/di/app_container.dart';
import 'package:okanzo/domain/model/app_language.dart';
import 'package:okanzo/domain/model/guided_tour.dart';
import 'package:okanzo/domain/model/theme_mode.dart';
import 'package:okanzo/main.dart' as app;
import 'package:okanzo/ui/components/guided_tour_overlay.dart';
import 'package:okanzo/ui/components/guided_tour_previews.dart';
import 'package:okanzo/ui/components/guided_tour_welcome_dialog.dart';
import 'package:okanzo/ui/components/whats_new_dialog.dart';
import 'package:okanzo/ui/home/home_screen.dart';
import 'package:okanzo/ui/portfolio/portfolio_screen.dart';
import 'package:okanzo/ui/settings/settings_screen.dart';
import 'package:okanzo/ui/statistics/statistics_screen.dart';
import 'package:okanzo/util/screenshot_protection.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _tap(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final List<Map<String, Object>> screenshots = <Map<String, Object>>[];
  binding.reportData = <String, Object>{'screenshots': screenshots};

  Future<void> capture(WidgetTester tester, String name) async {
    await tester.pumpAndSettle();
    final RenderRepaintBoundary boundary = tester.renderObject(
      find.byKey(const ValueKey<String>('guided-tour-evidence')),
    );
    final ui.Image image = await boundary.toImage(
      pixelRatio: tester.view.devicePixelRatio,
    );
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw StateError('Screenshot encoding failed');
      screenshots.add(<String, Object>{
        'screenshotName': name,
        'bytes': bytes.buffer.asUint8List(),
      });
    } finally {
      image.dispose();
    }
  }

  testWidgets('Guided Tour end-to-end journey on Android emulator', (
    WidgetTester tester,
  ) async {
    late AppContainer container;
    late SharedPreferences prefs;
    late AppSettings originalSettings;
    late bool hadGuidedTourKey;
    await tester.runAsync(() async {
      prefs = await SharedPreferences.getInstance();
      hadGuidedTourKey = prefs.containsKey('guided_tour_seen');
      container = await AppContainer.create();
      originalSettings = container.settingsRepository.current;
      await prefs.remove('last_seen_version');
      await prefs.remove('guided_tour_seen');
      await prefs.reload();
      await container.settingsRepository.setGuidedTourSeen(false);
      await prefs.remove('guided_tour_seen');
      await container.settingsRepository.setBaseCurrency('USD');
      await container.settingsRepository.setLanguage(AppLanguage.english);
      await container.settingsRepository.setHideBalances(false);
      await container.settingsRepository.setAppearanceMode(AppThemeMode.dark);
      await ScreenshotProtection.setEnabled(false);
    });

    try {
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey<String>('guided-tour-evidence'),
          child: AppScope(container: container, child: const app.OkanzoApp()),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Brand-new first launch shows Welcome dialog with 1 min · Sample data pill
      expect(find.byType(GuidedTourWelcomeDialog), findsOneWidget);
      expect(find.text('1 min · Sample data'), findsOneWidget);
      expect(find.byType(WhatsNewDialog), findsNothing);
      await capture(tester, '01-first-launch-welcome-midnight');

      // 2. Start tour -> Step 1 (Home Net Worth with $148,400 sample preview)
      await _tap(tester, find.text('Start tour'));
      expect(find.byType(GuidedTourOverlay), findsOneWidget);
      expect(find.text('1 of 8'), findsOneWidget);
      expect(find.text('Sample preview'), findsOneWidget);
      expect(find.text('\$148,400'), findsOneWidget);
      await capture(tester, '02-step1-home-networth-sample');

      // 3. Step 2 (Home Add holding morph with Close footer)
      await _tap(tester, find.text('Next'));
      expect(find.text('2 of 8'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);
      await capture(tester, '03-step2-home-add-holding');

      // 4. Step 3 (Add Asset window preview with exact 12 × $225 = $2,700 & Save asset)
      await _tap(tester, find.text('Next'));
      expect(find.text('3 of 8'), findsOneWidget);
      expect(find.byType(GuidedTourHoldingPreview), findsOneWidget);
      expect(find.text('Add asset'), findsOneWidget);
      expect(find.text('Apple Inc.'), findsOneWidget);
      expect(find.text('\$2,700'), findsOneWidget);
      expect(find.text('Save asset'), findsOneWidget);
      await capture(tester, '04-step3-add-asset-window');

      // 5. Step 4 (Add Liability window preview with Currency, $14,500 & Save liability)
      await _tap(tester, find.text('Next'));
      expect(find.text('4 of 8'), findsOneWidget);
      expect(find.byType(GuidedTourHoldingPreview), findsOneWidget);
      expect(find.text('Add liability'), findsOneWidget);
      expect(find.text('Currency'), findsOneWidget);
      expect(find.text('Home Loan'), findsOneWidget);
      expect(find.text('Save liability'), findsOneWidget);
      await capture(tester, '05-step4-add-liability-window');

      // 6. Step 5 (Home Categories)
      await _tap(tester, find.text('Next'));
      expect(find.text('5 of 8'), findsOneWidget);
      expect(find.text('Valuables'), findsOneWidget);
      await capture(tester, '06-step5-home-categories');

      // 7. Step 6 (Statistics Overview donut chart)
      await _tap(tester, find.text('Next'));
      expect(find.text('6 of 8'), findsOneWidget);
      expect(find.byType(StatisticsScreen), findsOneWidget);
      expect(find.text('Overview'), findsOneWidget);
      await capture(tester, '07-step6-statistics-donut');

      // 8. Step 7 (Portfolios)
      await _tap(tester, find.text('Next'));
      expect(find.text('7 of 8'), findsOneWidget);
      expect(find.byType(PortfolioScreen), findsOneWidget);
      expect(find.text('Family'), findsOneWidget);
      await capture(tester, '08-step7-portfolios');

      // 9. Step 8 (Home Privacy & Settings live Hide Balances masking) -> Done restores real portfolio
      await _tap(tester, find.text('Next'));
      expect(find.text('8 of 8'), findsOneWidget);
      expect(find.text('\$ ••••'), findsOneWidget);
      await capture(tester, '09-step8-privacy-and-settings');

      await _tap(tester, find.text('Done'));
      expect(find.byType(GuidedTourOverlay), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.text('\$148,400'), findsNothing);
      expect(container.settingsRepository.current.guidedTourSeen, isTrue);

      // 10. Switch to Classic Light theme, open Settings, retake tour, test swipe, and exit early
      await tester.runAsync(
        () =>
            container.settingsRepository.setAppearanceMode(AppThemeMode.light),
      );
      await tester.pumpAndSettle();

      await _tap(tester, find.byTooltip('Settings'));
      expect(find.byType(SettingsScreen), findsOneWidget);
      await capture(tester, '10-settings-retake-entry-light');

      await _tap(
        tester,
        find.byKey(const ValueKey<String>('settings-guided-tour-card')),
      );
      expect(find.byType(SettingsScreen), findsNothing);
      expect(find.byType(GuidedTourOverlay), findsOneWidget);
      expect(find.text('1 of 8'), findsOneWidget);
      await capture(tester, '11-retake-tour-light-theme');

      // Swipe left on card advances to Step 2
      await tester.drag(
        find.byKey(const ValueKey<String>('guided-tour-card')),
        const Offset(-160, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 of 8'), findsOneWidget);

      // Exit early via Exit tour button
      await _tap(tester, find.byTooltip('Exit tour'));
      expect(find.byType(GuidedTourOverlay), findsNothing);
      expect(AppGuidedTour.steps.length, 8);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await container.settingsRepository.setBaseCurrency(
          originalSettings.baseCurrency,
        );
        await container.settingsRepository.setLanguage(
          originalSettings.language,
        );
        await container.settingsRepository.setHideBalances(
          originalSettings.hideBalances,
        );
        await container.settingsRepository.setAppearanceMode(
          originalSettings.appearanceMode,
        );
        await container.settingsRepository.setSelectedPortfolioId(
          originalSettings.selectedPortfolioId,
        );
        if (originalSettings.lastSeenVersion case final String version) {
          await container.settingsRepository.setLastSeenVersion(version);
        } else {
          await prefs.remove('last_seen_version');
        }
        if (hadGuidedTourKey) {
          await container.settingsRepository.setGuidedTourSeen(
            originalSettings.guidedTourSeen,
          );
        } else {
          await prefs.remove('guided_tour_seen');
        }
        try {
          await container.settingsRepository.setBlockScreenshots(
            originalSettings.blockScreenshots,
          );
        } on Object {
          // Best-effort restore on headless test surfaces.
        }
        await container.database.close();
        await container.settingsRepository.dispose();
      });
    }
  });
}
