import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:okanzo/data/repository/settings_repository.dart';
import 'package:okanzo/di/app_container.dart';
import 'package:okanzo/domain/model/app_language.dart';
import 'package:okanzo/domain/model/app_theme.dart';
import 'package:okanzo/domain/model/guided_tour.dart';
import 'package:okanzo/domain/model/theme_mode.dart';
import 'package:okanzo/main.dart' as app;
import 'package:okanzo/l10n/app_localizations.dart';
import 'package:okanzo/ui/components/guided_tour_overlay.dart';
import 'package:okanzo/ui/components/guided_tour_previews.dart';
import 'package:okanzo/ui/components/guided_tour_welcome_dialog.dart';
import 'package:okanzo/ui/components/net_worth_trend_card.dart';
import 'package:okanzo/ui/components/whats_new_dialog.dart';
import 'package:okanzo/ui/home/home_screen.dart';
import 'package:okanzo/ui/home/net_worth_card.dart';
import 'package:okanzo/ui/portfolio/portfolio_screen.dart';
import 'package:okanzo/ui/settings/settings_screen.dart';
import 'package:okanzo/ui/statistics/statistics_screen.dart';
import 'package:okanzo/util/screenshot_protection.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_sqlcipher/sqflite.dart' show getDatabasesPath;

Future<void> _tap(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Rect _expectUnobscuredHighlight(
  WidgetTester tester, {
  List<String> labels = const <String>[],
}) {
  final GuidedTourOverlay overlay = tester.widget(
    find.byType(GuidedTourOverlay),
  );
  final Rect highlight = tester.getRect(find.byKey(overlay.anchorKey));
  final Rect tip = tester.getRect(
    find.byKey(const ValueKey<String>('guided-tour-card')),
  );
  expect(tip.overlaps(highlight), isFalse);
  for (final String label in labels) {
    final Rect content = tester.getRect(find.text(label));
    expect(highlight.intersect(content), content);
  }
  return highlight;
}

Future<void> _waitForTapPreview(WidgetTester tester) async {
  final Finder preview = find.byKey(
    const ValueKey<String>('guided-tour-tap-preview'),
  );
  for (int frame = 0; frame < 30 && preview.evaluate().isEmpty; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(preview, findsOneWidget);
}

void _expectTourStep(WidgetTester tester, int index, AppLocalizations strings) {
  final GuidedTourOverlay overlay = tester.widget(
    find.byType(GuidedTourOverlay),
  );
  expect(overlay.session.stepIndex, index);
  final Finder tip = find.byKey(const ValueKey<String>('guided-tour-card'));
  expect(
    find.descendant(
      of: tip,
      matching: find.text(strings.text(AppGuidedTour.steps[index].title)),
    ),
    findsOneWidget,
  );
  if (index > 0) {
    final RenderParagraph back = tester.renderObject(
      find.descendant(of: tip, matching: find.text(strings.text('Back'))),
    );
    expect(back.didExceedMaxLines, isFalse);
  }
  _expectUnobscuredHighlight(tester);
  switch (index) {
    case 0:
      expect(find.text('\$148,400'), findsOneWidget);
      expect(find.text('\$162,900'), findsOneWidget);
      expect(find.text('\$14,500'), findsOneWidget);
    case 1:
      expect(
        find.descendant(
          of: find.byType(GuidedTourAddHoldingPreview),
          matching: find.text(strings.text('Add holding')),
        ),
        findsOneWidget,
      );
      expect(find.text(strings.text('An asset')), findsNothing);
      expect(find.text(strings.text('A liability')), findsNothing);
    case 2:
    case 3:
      _expectUnobscuredHighlight(
        tester,
        labels: <String>[strings.text('Type'), strings.text('Currency')],
      );
      expect(
        find.text(strings.text('All required details are ready.')),
        findsOneWidget,
      );
    case 4:
      _expectUnobscuredHighlight(
        tester,
        labels: <String>['Apple Inc.', 'Global Index ETF'],
      );
      expect(find.byKey(const ValueKey<String>('add-holding')), findsNothing);
      expect(find.byType(GuidedTourAddHoldingPreview), findsNothing);
    case 5:
      expect(find.text('91%'), findsOneWidget);
      expect(find.text('91.8%'), findsOneWidget);
    case 6:
      expect(find.text('Business'), findsOneWidget);
      expect(find.text('\$56,730'), findsOneWidget);
      expect(find.text('\$42,900'), findsOneWidget);
      expect(find.text(strings.text('Viewing')), findsOneWidget);
    case 7:
      _expectUnobscuredHighlight(tester, labels: <String>['\$ ••••']);
      final GlobalKey? eye = overlay.tapAnchorKey;
      expect(eye, isNotNull);
      expect(
        tester.getRect(tip).overlaps(tester.getRect(find.byKey(eye!))),
        isFalse,
      );
  }
}

void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final List<Map<String, String>> evidence = <Map<String, String>>[];
  final List<Map<String, Object?>> tourStates = <Map<String, Object?>>[];
  binding.reportData = <String, Object>{
    'tourEvidence': evidence,
    'tourStates': tourStates,
  };

  Future<void> capture(
    WidgetTester tester,
    String name, {
    bool settle = true,
  }) async {
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
    debugPrint('Capturing tour parity: $name');
    final RenderRepaintBoundary boundary = tester.renderObject(
      find.byKey(const ValueKey<String>('guided-tour-evidence')),
    );
    final ui.Image image = await boundary.toImage(
      pixelRatio: tester.view.devicePixelRatio,
    );
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw StateError('Screenshot encoding failed');
      final String? filePath = await tester.runAsync(() async {
        final Directory directory = Directory(
          path.join(await getDatabasesPath(), 'tour-evidence'),
        );
        await directory.create(recursive: true);
        final File file = File(path.join(directory.path, '$name.png'));
        await file.writeAsBytes(bytes.buffer.asUint8List());
        return file.path;
      });
      if (filePath == null) {
        throw StateError('Screenshot write did not complete');
      }
      evidence.add(<String, String>{'name': name, 'path': filePath});
      final GuidedTourOverlay? overlay = tester
          .widgetList<GuidedTourOverlay>(find.byType(GuidedTourOverlay))
          .firstOrNull;
      if (overlay != null) {
        final Finder tip = find.byKey(
          const ValueKey<String>('guided-tour-card'),
        );
        final Rect target = tester.getRect(find.byKey(overlay.anchorKey));
        final Rect tipRect = tester.getRect(tip);
        tourStates.add(<String, Object?>{
          'scene': name,
          'step': overlay.session.stepIndex + 1,
          'copy': tester
              .widgetList<Text>(
                find.descendant(of: tip, matching: find.byType(Text)),
              )
              .map((text) => text.data ?? text.textSpan?.toPlainText())
              .toList(),
          'target': <double>[
            target.left,
            target.top,
            target.width,
            target.height,
          ],
          'tip': <double>[
            tipRect.left,
            tipRect.top,
            tipRect.width,
            tipRect.height,
          ],
          'overlap': target.overlaps(tipRect),
        });
      }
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
    late final int portfolioId;
    late final List<Map<String, Object?>> assetsBefore;
    late final List<Map<String, Object?>> liabilitiesBefore;
    await tester.runAsync(() async {
      prefs = await SharedPreferences.getInstance();
      hadGuidedTourKey = prefs.containsKey('guided_tour_seen');
      final SettingsRepository snapshot = SettingsRepository(prefs);
      originalSettings = snapshot.current;
      await snapshot.dispose();
      await prefs.remove('last_seen_version');
      await prefs.remove('guided_tour_seen');
      await prefs.reload();
      container = await AppContainer.create(preferences: prefs);
      await container.settingsRepository.setBaseCurrency('USD');
      await container.settingsRepository.setLanguage(AppLanguage.english);
      await container.settingsRepository.setAppLockEnabled(false);
      await container.settingsRepository.setHideBalances(false);
      await container.settingsRepository.setAppearanceMode(AppThemeMode.dark);
      await container.settingsRepository.setAppTheme(AppTheme.classic);
      await ScreenshotProtection.setEnabled(false);
      portfolioId = await container.portfolioRepository
          .ensureDefaultPortfolio();
      assetsBefore = (await container.assetRepository.getForPortfolio(
        portfolioId,
      )).map((asset) => asset.toMap()).toList();
      liabilitiesBefore = (await container.liabilityRepository.getForPortfolio(
        portfolioId,
      )).map((liability) => liability.toMap()).toList();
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

      // Step 2 spotlights the unified Add holding button directly.
      await tester.tapAt(const Offset(8, 100));
      await tester.pump();
      await _waitForTapPreview(tester);
      await tester.pumpAndSettle();
      expect(find.text('2 of 8'), findsOneWidget);
      expect(find.byType(GuidedTourAddHoldingPreview), findsOneWidget);
      expect(find.text('An asset'), findsNothing);
      _expectUnobscuredHighlight(tester);
      await capture(tester, '03-step2-home-add-holding');

      // 4. Step 3 (Unified New entry Asset preview with exact 12 × $225 = $2,700 & Save asset)
      await _tap(tester, find.text('Next'));
      expect(find.text('3 of 8'), findsOneWidget);
      expect(find.byType(GuidedTourHoldingPreview), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(GuidedTourHoldingPreview),
          matching: find.text('New entry'),
        ),
        findsOneWidget,
      );
      expect(find.text('Added to net worth'), findsOneWidget);
      expect(find.text('Apple Inc.'), findsOneWidget);
      expect(find.text('\$2,700'), findsOneWidget);
      expect(find.text('Save asset'), findsOneWidget);
      _expectUnobscuredHighlight(tester, labels: <String>['Type', 'Currency']);
      await capture(tester, '04-step3-add-asset-window');

      // 5. Step 4 (Unified New entry Liability preview with Currency, $14,500 & Save liability)
      await _tap(tester, find.text('Next'));
      expect(find.text('4 of 8'), findsOneWidget);
      expect(find.byType(GuidedTourHoldingPreview), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(GuidedTourHoldingPreview),
          matching: find.text('New entry'),
        ),
        findsOneWidget,
      );
      expect(find.text('Subtracted from net worth'), findsOneWidget);
      expect(find.text('Currency'), findsOneWidget);
      expect(find.text('Home Loan'), findsOneWidget);
      expect(find.text('Save liability'), findsOneWidget);
      _expectUnobscuredHighlight(tester, labels: <String>['Type', 'Currency']);
      await capture(tester, '05-step4-add-liability-window');

      // Step 5 reveals holdings inside the growing spotlight.
      await tester.tap(find.text('Next'));
      await tester.pump();
      await _waitForTapPreview(tester);
      expect(find.text('Apple Inc.'), findsNothing);
      final Rect collapsedCategory = _expectUnobscuredHighlight(tester);
      await capture(tester, '06a-step5-collapsed-category', settle: false);
      await tester.pumpAndSettle();
      expect(find.text('5 of 8'), findsOneWidget);
      expect(find.text('Valuables'), findsOneWidget);
      final Rect expandedCategory = _expectUnobscuredHighlight(
        tester,
        labels: <String>['Apple Inc.', 'Global Index ETF'],
      );
      expect(expandedCategory.height, greaterThan(collapsedCategory.height));
      expect(find.byKey(const ValueKey<String>('add-holding')), findsNothing);
      expect(find.byType(GuidedTourAddHoldingPreview), findsNothing);
      await capture(tester, '06-step5-home-categories');

      // 7. Step 6 (Portfolio growth trend chart in Statistics)
      await _tap(tester, find.text('Next'));
      expect(find.text('6 of 8'), findsOneWidget);
      expect(find.byType(StatisticsScreen), findsOneWidget);
      expect(find.byType(NetWorthTrendCard), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('trend-inspect-date-pill')),
        findsOneWidget,
      );
      _expectUnobscuredHighlight(tester);
      await capture(tester, '07-step6-portfolio-growth-trend');

      // 8. Step 7 (Portfolios)
      await _tap(tester, find.text('6 of 8'));
      expect(find.byType(PopupMenuItem<int>), findsNWidgets(8));
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('guided-tour-step-dot-6')),
      );
      expect(find.text('7 of 8'), findsOneWidget);
      expect(find.byType(PortfolioScreen), findsOneWidget);
      expect(find.text('Family'), findsOneWidget);
      await capture(tester, '08-step7-portfolios');

      // 9. Step 8 (Home Privacy & Settings live Hide Balances masking) -> Done restores real portfolio
      await _tap(tester, find.text('Next'));
      expect(find.text('8 of 8'), findsOneWidget);
      expect(find.text('\$ ••••'), findsOneWidget);
      _expectUnobscuredHighlight(tester, labels: <String>['\$ ••••']);
      final Rect netWorth = tester.getRect(find.byType(NetWorthCard));
      final Rect tip = tester.getRect(
        find.byKey(const ValueKey<String>('guided-tour-card')),
      );
      expect(tip.overlaps(netWorth), isFalse);
      await capture(tester, '09-step8-privacy-and-settings');

      await _tap(tester, find.text('Done'));
      expect(find.byType(GuidedTourOverlay), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.text('\$148,400'), findsNothing);
      expect(container.settingsRepository.current.guidedTourSeen, isTrue);
      await tester.runAsync(() async {
        expect(
          (await container.assetRepository.getForPortfolio(portfolioId))
              .map((asset) => asset.toMap())
              .toList(),
          assetsBefore,
        );
        expect(
          (await container.liabilityRepository.getForPortfolio(portfolioId))
              .map((liability) => liability.toMap())
              .toList(),
          liabilitiesBefore,
        );
      });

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

      const AppLocalizations en = AppLocalizations(Locale('en'));
      Future<void> replayAll(
        String scene,
        AppLocalizations strings, {
        bool captureEveryStep = false,
      }) async {
        await _tap(tester, find.byTooltip(strings.text('Settings')));
        await _tap(
          tester,
          find.byKey(const ValueKey<String>('settings-guided-tour-card')),
        );
        for (int index = 0; index < 8; index++) {
          _expectTourStep(tester, index, strings);
          if (captureEveryStep || <int>{2, 4, 7}.contains(index)) {
            await capture(tester, '$scene-step${index + 1}');
          }
          await _tap(
            tester,
            find.byKey(const ValueKey<String>('guided-tour-primary')),
          );
        }
        expect(find.byType(GuidedTourOverlay), findsNothing);
      }

      await replayAll('light', en, captureEveryStep: true);
      for (final AppTheme style in <AppTheme>[
        AppTheme.sculpted,
        AppTheme.liquidGlass,
      ]) {
        await tester.runAsync(
          () => container.settingsRepository.setAppTheme(style),
        );
        await tester.pumpAndSettle();
        await replayAll(style.name, en);
      }
      await tester.runAsync(
        () => container.settingsRepository.setLanguage(AppLanguage.arabic),
      );
      await tester.pumpAndSettle();
      await replayAll('arabic-rtl', const AppLocalizations(Locale('ar')));
      await tester.runAsync(() async {
        expect(
          (await container.assetRepository.getForPortfolio(portfolioId))
              .map((asset) => asset.toMap())
              .toList(),
          assetsBefore,
        );
        expect(
          (await container.liabilityRepository.getForPortfolio(portfolioId))
              .map((liability) => liability.toMap())
              .toList(),
          liabilitiesBefore,
        );
      });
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
        await container.settingsRepository.setAppTheme(
          originalSettings.appTheme,
        );
        await container.settingsRepository.setAppLockEnabled(
          originalSettings.appLockEnabled,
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
        await container.settingsRepository.setBlockScreenshots(
          originalSettings.blockScreenshots,
        );
        await ScreenshotProtection.setEnabled(
          originalSettings.blockScreenshots,
        );
        expect(
          await ScreenshotProtection.isEnabled(),
          originalSettings.blockScreenshots,
        );
        await container.database.close();
        await container.settingsRepository.dispose();
      });
    }
  });
}
