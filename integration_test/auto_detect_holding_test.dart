import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:okanzo/data/local/entity/asset_entity.dart';
import 'package:okanzo/data/local/entity/liability_entity.dart';
import 'package:okanzo/data/repository/settings_repository.dart';
import 'package:okanzo/di/app_container.dart';
import 'package:okanzo/domain/model/app_language.dart';
import 'package:okanzo/domain/model/app_theme.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/domain/model/holding_type.dart';
import 'package:okanzo/domain/model/liability_type.dart';
import 'package:okanzo/domain/model/release_notes.dart';
import 'package:okanzo/domain/model/stock_exchange.dart';
import 'package:okanzo/domain/model/theme_mode.dart';
import 'package:okanzo/main.dart' as app;
import 'package:okanzo/ui/asset/asset_form_state.dart'
    show numberPrecisionError;
import 'package:okanzo/ui/components/form_components.dart';
import 'package:okanzo/ui/components/holding_editor_chrome.dart';
import 'package:okanzo/ui/components/holding_saved_summary_screen.dart';
import 'package:okanzo/ui/holding/holding_create_screen.dart';
import 'package:okanzo/ui/home/home_screen.dart';
import 'package:okanzo/util/screenshot_protection.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/device_test_cleanup.dart';

const bool _captureScreenshots = bool.fromEnvironment('CAPTURE_SCREENSHOTS');

Finder _field(String label) => find.byWidgetPredicate(
  (Widget widget) => widget is LabeledTextField && widget.label == label,
);

Finder _editorScrollable() {
  final Finder scoped = find.descendant(
    of: find.byType(HoldingCreateScreen),
    matching: find.byType(Scrollable),
  );
  return scoped.evaluate().isNotEmpty
      ? scoped.first
      : find.byType(Scrollable).first;
}

Future<void> _tapVisible(
  WidgetTester tester,
  Finder target, {
  Finder? scrollable,
}) async {
  final Finder list = scrollable ?? _editorScrollable();
  if (target.evaluate().isEmpty && list.evaluate().isNotEmpty) {
    await tester.scrollUntilVisible(target, 120, scrollable: list);
  }
  if (find
      .ancestor(of: target, matching: find.byType(Scrollable))
      .evaluate()
      .isNotEmpty) {
    await Scrollable.ensureVisible(tester.element(target), alignment: 0.3);
  } else {
    await tester.ensureVisible(target);
  }
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _enterVisible(
  WidgetTester tester,
  String label,
  String value,
) async {
  final Finder field = _field(label);
  if (field.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      field,
      120,
      scrollable: _editorScrollable(),
    );
  }
  await Scrollable.ensureVisible(tester.element(field), alignment: 0.3);
  await tester.pumpAndSettle();
  await tester.enterText(
    find.descendant(of: field, matching: find.byType(TextField)),
    value,
  );
  await tester.pumpAndSettle();
}

Finder get _saveButton => find.descendant(
  of: find.byType(HoldingEditorFooter),
  matching: find.byType(FilledButton),
);

Future<void> _wait(
  WidgetTester tester,
  bool Function() ready,
  String description,
) async {
  final Stopwatch timer = Stopwatch()..start();
  while (!ready()) {
    if (timer.elapsed > const Duration(seconds: 45)) {
      fail('Timed out waiting for $description');
    }
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull, reason: description);
  }
  await tester.pumpAndSettle();
}

Future<void> _capture(
  IntegrationTestWidgetsFlutterBinding binding,
  WidgetTester tester,
  String name,
) async {
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pumpAndSettle();
  await binding.takeScreenshot(name);
}

void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'unified entry creation automatically detects Assets and Liabilities by type',
    (WidgetTester tester) async {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final Map<String, Object?> original = <String, Object?>{
        for (final String key in <String>[
          'app_theme',
          'theme_mode',
          'app_language',
          'base_currency',
          'hide_balances',
          'simple_net_worth',
          'block_screenshots',
          'app_lock_enabled',
          'last_seen_version',
          'guided_tour_seen',
          'preferred_stock_exchanges',
        ])
          key: prefs.get(key),
      };
      final bool originalBlockScreenshots =
          (original['block_screenshots'] as bool?) ?? true;

      AppContainer? container;
      int? portfolioId;
      try {
        final SettingsRepository setup = SettingsRepository(prefs);
        try {
          await setup.setAppTheme(AppTheme.classic);
          await setup.setAppearanceMode(AppThemeMode.dark);
          await setup.setLanguage(AppLanguage.english);
          await setup.setBaseCurrency('USD');
          await setup.setHideBalances(false);
          await setup.setSimpleNetWorth(false);
          await setup.setAppLockEnabled(false);
          if (_captureScreenshots) {
            await setup.setBlockScreenshots(false);
          }
          await setup.setLastSeenVersion(AppReleaseNotes.currentVersion);
          await setup.setGuidedTourSeen(true);
          await setup.setPreferredExchanges(<StockExchange>[StockExchange.us]);
        } finally {
          await setup.dispose();
        }
        if (_captureScreenshots) {
          await ScreenshotProtection.setEnabled(false);
        }

        await app.main();
        await _wait(
          tester,
          () => find.byType(HomeScreen).evaluate().isNotEmpty,
          'HomeScreen startup',
        );
        if (_captureScreenshots) {
          await binding.convertFlutterSurfaceToImage();
          await tester.pumpAndSettle();
        }

        container = AppScope.of(tester.element(find.byType(app.OkanzoApp)));
        portfolioId = await container.portfolioRepository.create(
          _captureScreenshots
              ? 'Sample portfolio'
              : 'Auto-detect ${DateTime.now().millisecondsSinceEpoch}',
        );
        await container.settingsRepository.setSelectedPortfolioId(portfolioId);
        await container.assetRepository.save(
          AssetEntity(
            portfolioId: portfolioId,
            type: AssetType.cash,
            name: 'Emergency reserve',
            currency: 'USD',
            manualValue: 12400,
            createdAt: 0,
            updatedAt: 0,
          ),
        );
        await container.liabilityRepository.save(
          LiabilityEntity(
            portfolioId: portfolioId,
            type: LiabilityType.loan,
            name: 'Auto loan',
            currency: 'USD',
            amount: 3200,
            createdAt: 0,
            updatedAt: 0,
          ),
        );
        await tester.pumpAndSettle();

        // 1. Tap "Add holding" directly from the Assets tab -> opens unified
        // New entry with Asset automatically detected.
        await tester.tap(find.byKey(const ValueKey<String>('add-holding')));
        await tester.pumpAndSettle();
        expect(find.byType(HoldingCreateScreen), findsOneWidget);
        expect(find.text('OKANZO'), findsNothing);
        expect(find.text('New asset'), findsNothing);
        expect(find.text('New liability'), findsNothing);
        expect(find.text('An asset'), findsNothing);
        expect(find.text('A liability'), findsNothing);
        expect(find.text('New entry'), findsOneWidget);
        expect(find.text('Asset'), findsOneWidget);
        expect(find.text('Added to net worth'), findsOneWidget);
        if (_captureScreenshots) {
          await _capture(binding, tester, 'after-01-unified-new-entry-asset');
        }

        // 2. Open the unified type picker -> shows grouped Assets and Liabilities.
        await _tapVisible(
          tester,
          find.byKey(const ValueKey<String>('holding-type-chip')),
        );
        expect(find.text('Choose type'), findsOneWidget);
        expect(
          find.text('Asset or liability is detected automatically'),
          findsOneWidget,
        );
        final Finder creditCardRow = find.byKey(
          const ValueKey<HoldingType>(
            HoldingType.liability(LiabilityType.creditCard),
          ),
        );
        if (creditCardRow.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            creditCardRow,
            120,
            scrollable: find.descendant(
              of: find.byKey(const ValueKey<String>('holding-type-list')),
              matching: find.byType(Scrollable),
            ),
          );
        }
        await tester.pumpAndSettle();
        if (_captureScreenshots) {
          await _capture(binding, tester, 'after-02-grouped-choose-type-sheet');
        }

        // 3. Select Credit card -> automatically switches to Liability.
        await tester.tap(creditCardRow);
        await tester.pumpAndSettle();
        expect(find.text('Liability'), findsOneWidget);
        expect(find.text('Subtracted from net worth'), findsOneWidget);
        expect(_field('Outstanding amount'), findsOneWidget);

        await _enterVisible(tester, 'Outstanding amount', '1450');
        await _enterVisible(tester, 'Name', 'Sapphire card');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        if (_captureScreenshots) {
          await _capture(binding, tester, 'after-03-auto-detected-liability');
        }

        // 4. Save -> persists liability, opens summary, and switches Home to
        // the Liabilities tab automatically.
        await tester.ensureVisible(_saveButton);
        await tester.pumpAndSettle();
        await tester.tap(_saveButton);
        await _wait(
          tester,
          () => find.byType(HoldingSavedSummaryScreen).evaluate().isNotEmpty,
          'credit card saved summary',
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('back-to-portfolio')),
        );
        await _wait(
          tester,
          () => find.byType(HomeScreen).evaluate().isNotEmpty,
          'saved credit card liability on Home',
        );
        expect(find.text('Credit card'), findsOneWidget);
        expect(find.text(r'$7,750'), findsOneWidget);
        if (_captureScreenshots) {
          await _capture(binding, tester, 'after-04-saved-on-home-liabilities');
        }

        // 5. From the Liabilities tab, tap "Add holding" -> starts at Loan
        // (Liability), then switch to Other asset -> auto-detects Asset and
        // switches Home to Assets!
        await tester.tap(find.byKey(const ValueKey<String>('add-holding')));
        await tester.pumpAndSettle();
        expect(find.text('Liability'), findsOneWidget);
        expect(find.text('Subtracted from net worth'), findsOneWidget);

        await _tapVisible(
          tester,
          find.byKey(const ValueKey<String>('holding-type-chip')),
        );
        final Finder otherAssetRow = find.byKey(
          const ValueKey<HoldingType>(HoldingType.asset(AssetType.other)),
        );
        await _tapVisible(
          tester,
          otherAssetRow,
          scrollable: find.descendant(
            of: find.byKey(const ValueKey<String>('holding-type-list')),
            matching: find.byType(Scrollable),
          ),
        );
        expect(find.text('Asset'), findsOneWidget);
        expect(find.text('Added to net worth'), findsOneWidget);
        expect(find.text('Other asset'), findsOneWidget);

        await _enterVisible(tester, 'Name', 'Vintage watch');
        await _enterVisible(tester, 'Value', '9999999999999999');
        expect(find.text(numberPrecisionError), findsOneWidget);
        expect(tester.widget<FilledButton>(_saveButton).onPressed, isNull);

        await _enterVisible(tester, 'Value', '800');
        expect(find.text(numberPrecisionError), findsNothing);
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await tester.tap(_saveButton);
        await _wait(
          tester,
          () => find.byType(HoldingSavedSummaryScreen).evaluate().isNotEmpty,
          'other asset saved summary',
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('back-to-portfolio')),
        );
        await _wait(
          tester,
          () => find.byType(HomeScreen).evaluate().isNotEmpty,
          'saved other asset on Home',
        );
        expect(find.text('Other'), findsOneWidget);
        expect(find.text(r'$8,550'), findsOneWidget);

        // 6. Verify Liquid Glass Light & OLED Dark appearance with unified sheet
        // search and inline Cancel.
        if (!_captureScreenshots) {
          for (final AppThemeMode mode in <AppThemeMode>[
            AppThemeMode.light,
            AppThemeMode.oledDark,
          ]) {
            await container.settingsRepository.setAppTheme(
              AppTheme.liquidGlass,
            );
            await container.settingsRepository.setAppearanceMode(mode);
            await tester.pumpAndSettle();

            await tester.tap(find.byKey(const ValueKey<String>('add-holding')));
            await tester.pumpAndSettle();
            expect(find.byType(HoldingCreateScreen), findsOneWidget);
            expect(find.text('OKANZO'), findsNothing);
            expect(tester.takeException(), isNull);

            await _tapVisible(
              tester,
              find.byKey(const ValueKey<String>('holding-type-chip')),
            );
            await tester.tap(
              find.byKey(const ValueKey<String>('picker-search-button')),
            );
            await tester.pumpAndSettle();
            await tester.enterText(
              find.byKey(const ValueKey<String>('holding-type-search-field')),
              'Mortgage',
            );
            await tester.pumpAndSettle();
            expect(find.text('Liabilities'), findsOneWidget);
            expect(find.text('Assets'), findsNothing);

            await tester.tap(
              find.byKey(
                const ValueKey<HoldingType>(
                  HoldingType.liability(LiabilityType.mortgage),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.text('Liability'), findsOneWidget);
            expect(find.text('Subtracted from net worth'), findsOneWidget);

            await tester.tap(
              find.descendant(
                of: find.byType(HoldingEditorFooter),
                matching: find.byType(OutlinedButton),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.byType(HoldingCreateScreen), findsNothing);
          }
        }
      } finally {
        await runDeviceTestCleanup(<DeviceTestCleanupStep>[
          (
            'restore native screenshot protection',
            () => ScreenshotProtection.setEnabled(originalBlockScreenshots),
          ),
          if ((portfolioId, container) case (
            final int id,
            final AppContainer appContainer,
          ))
            (
              'delete auto-detect test portfolio',
              () async {
                if (await appContainer.portfolioRepository.getById(id) !=
                    null) {
                  await appContainer.portfolioRepository.delete(id);
                }
              },
            ),
          for (final MapEntry<String, Object?> entry in original.entries)
            (
              'restore ${entry.key}',
              () => restoreDeviceTestPreference(prefs, entry.key, entry.value),
            ),
          ('reload preferences', prefs.reload),
        ]);
      }
    },
  );
}
