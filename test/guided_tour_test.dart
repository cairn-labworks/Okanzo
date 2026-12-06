import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:okanzo/data/backup/backup_repository.dart';
import 'package:okanzo/data/local/entity/asset_entity.dart';
import 'package:okanzo/data/local/entity/liability_entity.dart';
import 'package:okanzo/data/local/entity/portfolio_entity.dart';
import 'package:okanzo/data/repository/asset_repository.dart';
import 'package:okanzo/data/repository/currency_converter.dart';
import 'package:okanzo/data/repository/fx_repository.dart';
import 'package:okanzo/data/repository/liability_repository.dart';
import 'package:okanzo/data/repository/portfolio_repository.dart';
import 'package:okanzo/data/repository/settings_repository.dart';
import 'package:okanzo/di/app_container.dart';
import 'package:okanzo/domain/model/app_language.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/domain/model/guided_tour.dart';
import 'package:okanzo/domain/model/liability_type.dart';
import 'package:okanzo/domain/model/release_notes.dart';
import 'package:okanzo/l10n/app_localizations.dart';
import 'package:okanzo/main.dart';
import 'package:okanzo/ui/components/guided_tour_overlay.dart';
import 'package:okanzo/ui/components/guided_tour_previews.dart';
import 'package:okanzo/ui/components/guided_tour_welcome_dialog.dart';
import 'package:okanzo/ui/components/whats_new_dialog.dart';
import 'package:okanzo/ui/home/home_screen.dart';
import 'package:okanzo/ui/lock/lock_screen.dart';
import 'package:okanzo/ui/navigation/guided_tour_view_model.dart';
import 'package:okanzo/ui/portfolio/portfolio_screen.dart';
import 'package:okanzo/ui/settings/settings_screen.dart';
import 'package:okanzo/ui/statistics/statistics_screen.dart';
import 'package:okanzo/util/app_lock_coordinator.dart';
import 'package:okanzo/util/result.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_biometric_authenticator.dart';

class _FakePortfolioRepository extends Fake implements PortfolioRepository {
  _FakePortfolioRepository([List<PortfolioEntity>? seed])
    : _portfolios =
          seed ??
          const <PortfolioEntity>[
            PortfolioEntity(
              id: 1,
              name: 'My Portfolio',
              isDefault: true,
              createdAt: 0,
              updatedAt: 0,
            ),
          ];

  final List<PortfolioEntity> _portfolios;

  @override
  Stream<List<PortfolioEntity>> observeAll() =>
      Stream<List<PortfolioEntity>>.value(_portfolios);

  @override
  Future<int> ensureDefaultPortfolio([
    String defaultName = 'My Portfolio',
  ]) async => _portfolios.first.id;
}

class _FakeAssetRepository extends Fake implements AssetRepository {
  _FakeAssetRepository([this._seed = const <AssetEntity>[]]);

  final List<AssetEntity> _seed;

  @override
  Stream<List<AssetEntity>> observeForPortfolio(int portfolioId) =>
      Stream<List<AssetEntity>>.value(_seed);

  @override
  Future<List<AssetEntity>> getForPortfolio(int portfolioId) async => _seed;
}

class _FakeLiabilityRepository extends Fake implements LiabilityRepository {
  _FakeLiabilityRepository([this._seed = const <LiabilityEntity>[]]);

  final List<LiabilityEntity> _seed;

  @override
  Stream<List<LiabilityEntity>> observeForPortfolio(int portfolioId) =>
      Stream<List<LiabilityEntity>>.value(_seed);

  @override
  Future<List<LiabilityEntity>> getForPortfolio(int portfolioId) async => _seed;
}

class _FakeFxRepository extends Fake implements FxRepository {
  @override
  Stream<CurrencyConverter> get converter =>
      Stream<CurrencyConverter>.value(const CurrencyConverter.empty());

  @override
  Future<Result<void>> ensureFreshRates([int maxAgeMillis = 0]) async =>
      Result<void>.success(null);

  @override
  Future<int?> latestTimestamp() async => null;
}

class _FakeBackupRepository extends Fake implements BackupRepository {}

class _TourTestContainer extends Fake implements AppContainer {
  _TourTestContainer(
    this.settingsRepository, {
    List<AssetEntity> assets = const <AssetEntity>[],
    List<LiabilityEntity> liabilities = const <LiabilityEntity>[],
  }) : assetRepository = _FakeAssetRepository(assets),
       liabilityRepository = _FakeLiabilityRepository(liabilities);

  @override
  final SettingsRepository settingsRepository;

  @override
  final AppLockCoordinator appLock = AppLockCoordinator(
    authenticator: FakeBiometricAuthenticator(),
  );

  @override
  final PortfolioRepository portfolioRepository = _FakePortfolioRepository();

  @override
  final AssetRepository assetRepository;

  @override
  final LiabilityRepository liabilityRepository;

  @override
  final FxRepository fxRepository = _FakeFxRepository();

  @override
  final BackupRepository backupRepository = _FakeBackupRepository();
}

class _RejectingTourPrefs extends Fake implements SharedPreferences {
  _RejectingTourPrefs({this.throwOnWrite = false});

  final bool throwOnWrite;
  bool cachedSeen = false;
  int reloads = 0;

  @override
  String? getString(String key) => null;

  @override
  bool? getBool(String key) => key == 'guided_tour_seen' ? cachedSeen : null;

  @override
  int? getInt(String key) => null;

  @override
  List<String>? getStringList(String key) => null;

  @override
  Future<bool> setBool(String key, bool value) async {
    cachedSeen = value;
    if (throwOnWrite) throw StateError('Storage unavailable');
    return false;
  }

  @override
  Future<void> reload() async {
    reloads++;
    cachedSeen = false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences preferences;
  late SettingsRepository repository;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'base_currency': 'USD',
    });
    preferences = await SharedPreferences.getInstance();
    repository = SettingsRepository(preferences);
    addTearDown(repository.dispose);
  });

  group(
    'AppGuidedTour, GuidedTourSession & SettingsRepository.guidedTourSeen',
    () {
      test('pure GuidedTourSession & GuidedTourViewModel enforce bounds, step jumps, and stop', () {
        const GuidedTourSession idle = GuidedTourSession.inactive();
        expect(idle.isActive, isFalse);
        expect(idle.next(), idle);
        expect(idle.previous(), idle);
        expect(idle.goToStep(3), idle);

        final GuidedTourSession started = idle.start(99);
        expect(started.isActive, isTrue);
        expect(started.stepIndex, AppGuidedTour.steps.length - 1);
        expect(started.isLastStep, isTrue);
        expect(started.next().isActive, isFalse);

        final GuidedTourViewModel vm = GuidedTourViewModel();
        addTearDown(vm.dispose);
        int notifications = 0;
        vm.addListener(() => notifications++);

        vm.start();
        expect(vm.isActive, isTrue);
        expect(vm.stepIndex, 0);
        expect(vm.isFirstStep, isTrue);

        vm.previous(); // no-op at step 0
        final int afterNoop = notifications;
        expect(vm.stepIndex, 0);

        vm.goToStep(4);
        expect(vm.stepIndex, 4);
        expect(notifications, greaterThan(afterNoop));

        vm.goToStep(-5);
        expect(vm.stepIndex, 0);

        vm.stop();
        expect(vm.isActive, isFalse);
        expect(vm.stepIndex, 0);
      });

      test('resolves startup prompt across fresh install, upgrade, lock, and returning runs', () {
        expect(
          AppGuidedTour.resolveStartupPrompt(
            appLocked: true,
            lastSeenVersion: null,
            guidedTourSeen: false,
          ),
          StartupPrompt.deferredBehindLock,
        );
        expect(
          AppGuidedTour.resolveStartupPrompt(
            appLocked: false,
            lastSeenVersion: null,
            guidedTourSeen: false,
          ),
          StartupPrompt.guidedTourWelcome,
        );
        expect(
          AppGuidedTour.resolveStartupPrompt(
            appLocked: false,
            lastSeenVersion: '   ',
            guidedTourSeen: false,
          ),
          StartupPrompt.guidedTourWelcome,
        );
        expect(
          AppGuidedTour.resolveStartupPrompt(
            appLocked: false,
            lastSeenVersion: '1.6.0',
            guidedTourSeen: false,
            installedVersion: '1.6.1',
          ),
          StartupPrompt.whatsNew,
        );
        expect(
          AppGuidedTour.resolveStartupPrompt(
            appLocked: false,
            lastSeenVersion: '1.6.1',
            guidedTourSeen: false,
            installedVersion: '1.6.1',
          ),
          StartupPrompt.none,
        );
        expect(
          AppGuidedTour.resolveStartupPrompt(
            appLocked: false,
            lastSeenVersion: '1.6.1',
            guidedTourSeen: true,
            installedVersion: '1.6.1',
          ),
          StartupPrompt.none,
        );
      });

      test(
        'persists guidedTourSeen and rolls back on failed storage writes',
        () async {
          expect(repository.current.guidedTourSeen, isFalse);
          final List<bool> states = <bool>[];
          final StreamSubscription<AppSettings> sub = repository.settings
              .listen((AppSettings s) => states.add(s.guidedTourSeen));
          addTearDown(sub.cancel);
          await Future<void>.delayed(Duration.zero);

          await repository.setGuidedTourSeen(true);
          await Future<void>.delayed(Duration.zero);
          expect(repository.current.guidedTourSeen, isTrue);
          expect(states, <bool>[false, true]);

          final SettingsRepository reopened = SettingsRepository(preferences);
          addTearDown(reopened.dispose);
          expect(reopened.current.guidedTourSeen, isTrue);

          for (final bool throwOnWrite in <bool>[false, true]) {
            final _RejectingTourPrefs rejected = _RejectingTourPrefs(
              throwOnWrite: throwOnWrite,
            );
            final SettingsRepository failing = SettingsRepository(rejected);
            addTearDown(failing.dispose);
            await expectLater(
              failing.setGuidedTourSeen(true),
              throwsStateError,
            );
            expect(failing.current.guidedTourSeen, isFalse);
            expect(rejected.reloads, 1);
          }
        },
      );

      test('every Guided Tour step and dialog string is translated in all 20 non-English locales', () {
        const List<String> requiredCopy = <String>[
          'Welcome to Okanzo',
          'Track your net worth privately on your device, with no accounts or cloud. Take a quick tour of the key features?',
          'Multi-currency net worth & live quotes',
          'Allocation charts & multiple portfolios',
          'One-tap Hide balances & encrypted backups',
          'You can exit anytime or replay it later in Settings.',
          'Not now',
          'Start tour',
          'Take tour',
          'Guided tour',
          'Walk through key features and privacy controls',
          'Guided tour, release notes & privacy',
          'Exit tour',
          '1 min · Sample data',
          'Sample preview',
          'Done',
          'Next',
          'Step {number}',
          '{current} of {total}',
        ];

        expect(AppGuidedTour.steps, hasLength(8));
        for (final Locale locale in AppLocalizations.supportedLocales.skip(1)) {
          final AppLocalizations strings = AppLocalizations(locale);
          for (final String text in requiredCopy) {
            final String translated = strings.text(text);
            expect(translated.trim(), isNotEmpty, reason: '$locale: $text');
            expect(translated, isNot(text), reason: '$locale: $text');
          }
          for (final GuidedTourStep step in AppGuidedTour.steps) {
            final String title = strings.text(step.title);
            final String desc = strings.text(step.description);
            expect(title.trim(), isNotEmpty, reason: '$locale: ${step.title}');
            expect(title, isNot(step.title), reason: '$locale: ${step.title}');
            expect(
              desc.trim(),
              isNotEmpty,
              reason: '$locale: ${step.description}',
            );
            expect(
              desc,
              isNot(step.description),
              reason: '$locale: ${step.description}',
            );
          }
        }
      });
    },
  );

  group('First-launch welcome prompt & upgrade What\'s New integration', () {
    testWidgets(
      'shows Welcome dialog once on brand-new install without stacking WhatsNew, and respects Not now on relaunch',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          AppScope(
            container: _TourTestContainer(repository),
            child: const OkanzoApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(GuidedTourWelcomeDialog), findsOneWidget);
        expect(find.byType(WhatsNewDialog), findsNothing);
        expect(find.text('Welcome to Okanzo'), findsOneWidget);

        await tester.tap(find.text('Not now'));
        await tester.pumpAndSettle();

        expect(find.byType(GuidedTourWelcomeDialog), findsNothing);
        expect(find.byType(WhatsNewDialog), findsNothing);
        expect(repository.current.guidedTourSeen, isTrue);
        expect(
          repository.current.lastSeenVersion,
          AppReleaseNotes.currentVersion,
        );

        // Relaunching does not show either prompt again.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.pumpWidget(
          AppScope(
            container: _TourTestContainer(repository),
            child: const OkanzoApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(GuidedTourWelcomeDialog), findsNothing);
        expect(find.byType(WhatsNewDialog), findsNothing);
      },
    );

    testWidgets(
      'defers first-launch Welcome dialog behind AppLockGate until unlocked',
      (WidgetTester tester) async {
        await repository.setAppLockEnabled(true);
        await tester.pumpWidget(
          AppScope(
            container: _TourTestContainer(repository),
            child: const OkanzoApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(LockScreen), findsOneWidget);
        expect(find.byType(GuidedTourWelcomeDialog), findsNothing);

        await repository.setAppLockEnabled(false);
        await tester.pumpAndSettle();

        expect(find.byType(LockScreen), findsNothing);
        expect(find.byType(GuidedTourWelcomeDialog), findsOneWidget);
      },
    );

    testWidgets(
      'shows WhatsNewDialog with Take tour option when upgrading from an older version',
      (WidgetTester tester) async {
        await repository.setLastSeenVersion('1.6.0');
        await tester.pumpWidget(
          AppScope(
            container: _TourTestContainer(repository),
            child: const OkanzoApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(GuidedTourWelcomeDialog), findsNothing);
        expect(find.byType(WhatsNewDialog), findsOneWidget);
        expect(find.text('Take tour'), findsOneWidget);
        expect(find.text('Got it'), findsOneWidget);

        await tester.tap(find.text('Got it'));
        await tester.pumpAndSettle();

        expect(find.byType(WhatsNewDialog), findsNothing);
        expect(
          repository.current.lastSeenVersion,
          AppReleaseNotes.currentVersion,
        );
        expect(repository.current.guidedTourSeen, isTrue);
      },
    );
  });

  group(
    'Live Spotlight Guided Tour walkthrough, exit & zero idle overhead',
    () {
      testWidgets(
        'keeps GuidedTourOverlay completely unmounted during normal app usage',
        (WidgetTester tester) async {
          await repository.setLastSeenVersion(AppReleaseNotes.currentVersion);
          await repository.setGuidedTourSeen(true);

          await tester.pumpWidget(
            AppScope(
              container: _TourTestContainer(repository),
              child: const OkanzoApp(),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(GuidedTourOverlay), findsNothing);
          expect(tester.binding.hasScheduledFrame, isFalse);

          await tester.tap(find.text('Statistics'));
          await tester.pumpAndSettle();
          expect(find.byType(StatisticsScreen), findsOneWidget);
          expect(find.byType(GuidedTourOverlay), findsNothing);

          await tester.tap(find.text('Portfolios'));
          await tester.pumpAndSettle();
          expect(find.byType(PortfolioScreen), findsOneWidget);
          expect(find.byType(GuidedTourOverlay), findsNothing);
        },
      );

      testWidgets(
        'walks all 8 steps with illustrative sample values, Add Asset/Liability windows, step-dot jumps, Back, and restores empty portfolio on Done',
        (WidgetTester tester) async {
          await tester.pumpWidget(
            AppScope(
              container: _TourTestContainer(repository),
              child: const OkanzoApp(),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('Start tour'));
          await tester.pumpAndSettle();

          // Step 1: Home Net Worth shows illustrative sample data ($148,400), NOT $0.00
          expect(find.byType(GuidedTourOverlay), findsOneWidget);
          expect(find.text('1 of 8'), findsOneWidget);
          expect(find.text('Sample preview'), findsOneWidget);
          expect(find.text('Your private net-worth picture'), findsOneWidget);
          expect(find.text('\$148,400'), findsOneWidget);
          expect(find.text('No assets yet'), findsNothing);
          expect(find.text('Back'), findsNothing);

          // Step 2: Home - Expanded Add holding morph
          await tester.tap(find.text('Next'));
          await tester.pumpAndSettle();
          expect(find.text('2 of 8'), findsOneWidget);
          expect(find.text('Add assets & liabilities fast'), findsOneWidget);
          expect(find.text('Close'), findsOneWidget);
          expect(find.text('Back'), findsOneWidget);

          // Step 3: Add Asset window preview (Apple Inc., 12 × $225 = $2,700 + Save asset)
          await tester.tap(find.text('Next'));
          await tester.pumpAndSettle();
          expect(find.text('3 of 8'), findsOneWidget);
          expect(find.byType(GuidedTourHoldingPreview), findsOneWidget);
          expect(
            find.text('Live quotes, Valuables & appraisals'),
            findsOneWidget,
          );
          expect(find.text('Add asset'), findsOneWidget);
          expect(find.text('Apple Inc.'), findsOneWidget);
          expect(find.text('12 × \$225'), findsOneWidget);
          expect(find.text('\$2,700'), findsOneWidget);
          expect(find.text('Save asset'), findsOneWidget);

          // Step 4: Add Liability window preview (Home Loan, Currency, $14,500 above Save liability)
          await tester.tap(find.text('Next'));
          await tester.pumpAndSettle();
          expect(find.text('4 of 8'), findsOneWidget);
          expect(find.byType(GuidedTourHoldingPreview), findsOneWidget);
          expect(find.text('Track loans, cards & obligations'), findsOneWidget);
          expect(find.text('Add liability'), findsOneWidget);
          expect(find.text('Currency'), findsOneWidget);
          expect(find.text('Home Loan'), findsOneWidget);
          expect(find.text('Save liability'), findsOneWidget);

          // Step 5: Home - Categories populated with sample Stock, Valuables, Cash
          await tester.tap(find.text('Next'));
          await tester.pumpAndSettle();
          expect(find.text('5 of 8'), findsOneWidget);
          expect(find.byType(GuidedTourHoldingPreview), findsNothing);
          expect(find.text('Organize what you own and owe'), findsOneWidget);
          expect(find.text('Valuables'), findsOneWidget);

          // Step 6: Statistics shows real Overview donut chart (NOT 'Nothing to chart yet')
          await tester.tap(find.text('Next'));
          await tester.pumpAndSettle();
          expect(find.text('6 of 8'), findsOneWidget);
          expect(find.byType(StatisticsScreen), findsOneWidget);
          expect(find.text('See your breakdown at a glance'), findsOneWidget);
          expect(find.text('Overview'), findsOneWidget);
          expect(find.text('Nothing to chart yet'), findsNothing);

          // Back returns to Step 5 on Home
          await tester.tap(find.text('Back'));
          await tester.pumpAndSettle();
          expect(find.text('5 of 8'), findsOneWidget);
          expect(find.byType(StatisticsScreen), findsNothing);

          // Step-dot jump directly to Step 7 (Portfolios)
          await tester.tap(
            find.byKey(const ValueKey<String>('guided-tour-step-dot-6')),
          );
          await tester.pumpAndSettle();
          expect(find.text('7 of 8'), findsOneWidget);
          expect(find.byType(PortfolioScreen), findsOneWidget);
          expect(
            find.text('Separate portfolios for every goal'),
            findsOneWidget,
          );
          expect(find.text('Family'), findsOneWidget);

          // Step 8: Home - Privacy & Settings demonstrates live Hide Balances masking ($ ••••)
          await tester.tap(find.text('Next'));
          await tester.pumpAndSettle();
          expect(find.text('8 of 8'), findsOneWidget);
          expect(find.byType(HomeScreen), findsOneWidget);
          expect(
            find.text('One-tap privacy, backups & refresher'),
            findsOneWidget,
          );
          expect(find.text('\$ ••••'), findsOneWidget);
          expect(repository.current.hideBalances, isFalse);
          expect(find.text('Done'), findsOneWidget);

          // Done unmounts the overlay AND restores the user's real untouched empty portfolio!
          await tester.tap(find.text('Done'));
          await tester.pumpAndSettle();
          expect(find.byType(GuidedTourOverlay), findsNothing);
          expect(find.byType(HomeScreen), findsOneWidget);
          expect(find.text('No assets yet'), findsOneWidget);
          expect(find.text('\$148,400'), findsNothing);
        },
      );

      testWidgets(
        'supports early exit via Exit tour button and Android system Back, and launches via WhatsNew Take tour',
        (WidgetTester tester) async {
          await repository.setLastSeenVersion('1.6.0');
          await tester.pumpWidget(
            AppScope(
              container: _TourTestContainer(repository),
              child: const OkanzoApp(),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('Take tour'));
          await tester.pumpAndSettle();
          expect(find.byType(GuidedTourOverlay), findsOneWidget);
          expect(find.text('1 of 8'), findsOneWidget);

          // Advance to Step 2 and exit via close icon button
          await tester.tap(find.text('Next'));
          await tester.pumpAndSettle();
          expect(find.text('2 of 8'), findsOneWidget);
          await tester.tap(find.byTooltip('Exit tour'));
          await tester.pumpAndSettle();
          expect(find.byType(GuidedTourOverlay), findsNothing);

          // Re-mount fresh install to test system Back exit mid-tour
          SharedPreferences.setMockInitialValues(<String, Object>{
            'base_currency': 'USD',
          });
          final SharedPreferences freshPrefs =
              await SharedPreferences.getInstance();
          final SettingsRepository freshRepo = SettingsRepository(freshPrefs);
          addTearDown(freshRepo.dispose);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await tester.pumpWidget(
            AppScope(
              container: _TourTestContainer(freshRepo),
              child: const OkanzoApp(),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Start tour'));
          await tester.pumpAndSettle();
          expect(find.byType(GuidedTourOverlay), findsOneWidget);

          final bool popped = await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(popped, isTrue);
          expect(find.byType(GuidedTourOverlay), findsNothing);
          expect(find.byType(HomeScreen), findsOneWidget);
          expect(find.text('No assets yet'), findsOneWidget);
        },
      );

      testWidgets(
        'supports horizontal swipe gestures and preserves populated real holdings and Hide Balances',
        (WidgetTester tester) async {
          await repository.setLastSeenVersion(AppReleaseNotes.currentVersion);
          await repository.setGuidedTourSeen(true);
          await repository.setHideBalances(true);

          final List<AssetEntity> realAssets = <AssetEntity>[
            const AssetEntity(
              id: 11,
              portfolioId: 1,
              type: AssetType.cash,
              name: 'Real Checking',
              currency: 'USD',
              manualValue: 42000,
              createdAt: 0,
              updatedAt: 0,
            ),
          ];
          final List<LiabilityEntity> realLiabilities = <LiabilityEntity>[
            const LiabilityEntity(
              id: 22,
              portfolioId: 1,
              type: LiabilityType.creditCard,
              name: 'Real Card',
              currency: 'USD',
              amount: 1200,
              createdAt: 0,
              updatedAt: 0,
            ),
          ];

          await tester.pumpWidget(
            AppScope(
              container: _TourTestContainer(
                repository,
                assets: realAssets,
                liabilities: realLiabilities,
              ),
              child: const OkanzoApp(),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('\$ ••••'), findsOneWidget);
          expect(find.text('Cash'), findsOneWidget);

          // Retake tour from Settings
          await tester.tap(find.byTooltip('Settings'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey<String>('settings-guided-tour-card')),
          );
          await tester.pumpAndSettle();

          expect(find.text('1 of 8'), findsOneWidget);
          expect(find.text('\$148,400'), findsOneWidget);

          // Swipe left in LTR advances to Step 2
          await tester.fling(
            find.byKey(const ValueKey<String>('guided-tour-card')),
            const Offset(-280, 0),
            900,
          );
          await tester.pumpAndSettle();
          expect(find.text('2 of 8'), findsOneWidget);

          // Swipe right in LTR returns to Step 1
          await tester.fling(
            find.byKey(const ValueKey<String>('guided-tour-card')),
            const Offset(280, 0),
            900,
          );
          await tester.pumpAndSettle();
          expect(find.text('1 of 8'), findsOneWidget);

          // Exit restores real portfolio and real Hide Balances state untouched
          await tester.tap(find.byTooltip('Exit tour'));
          await tester.pumpAndSettle();
          expect(find.byType(GuidedTourOverlay), findsNothing);
          expect(repository.current.hideBalances, isTrue);
          expect(find.text('\$ ••••'), findsOneWidget);
          expect(find.text('Cash'), findsOneWidget);
          expect(find.text('Valuables'), findsNothing);
        },
      );

      testWidgets(
        'renders all 8 steps cleanly in Arabic RTL at 180% font scale, 200% editor/overlay scale, and all 8 steps on tablet NavigationRail',
        (WidgetTester tester) async {
          await repository.setLanguage(AppLanguage.arabic);
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(390, 844);
          tester.platformDispatcher.textScaleFactorTestValue = 1.8;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          const AppLocalizations ar = AppLocalizations(Locale('ar'));
          await tester.pumpWidget(
            AppScope(
              container: _TourTestContainer(repository),
              child: const OkanzoApp(),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text(ar.text('Start tour')));
          await tester.pumpAndSettle();

          // Verify RTL horizontal swipe advances Step 1 -> Step 2, then swipe back to Step 1
          await tester.fling(
            find.byKey(const ValueKey<String>('guided-tour-card')),
            const Offset(280, 0),
            900,
          );
          await tester.pumpAndSettle();
          expect(
            find.text(ar.text(AppGuidedTour.steps[1].title)),
            findsOneWidget,
          );
          await tester.fling(
            find.byKey(const ValueKey<String>('guided-tour-card')),
            const Offset(-280, 0),
            900,
          );
          await tester.pumpAndSettle();

          for (int i = 0; i < AppGuidedTour.steps.length; i++) {
            expect(
              find.text(ar.text(AppGuidedTour.steps[i].title)),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
            final String action = i == AppGuidedTour.steps.length - 1
                ? ar.text('Done')
                : ar.text('Next');
            await tester.tap(find.text(action));
            await tester.pumpAndSettle();
          }
          expect(find.byType(GuidedTourOverlay), findsNothing);

          // Verify GuidedTourHoldingPreview + GuidedTourOverlay handle 200% text scale on 320x480 without overflow
          tester.view.physicalSize = const Size(320, 480);
          tester.platformDispatcher.textScaleFactorTestValue = 2.0;
          for (final bool isAsset in <bool>[true, false]) {
            final GlobalKey anchor = GlobalKey();
            await tester.pumpWidget(
              MaterialApp(
                locale: const Locale('ar'),
                supportedLocales: AppLocalizations.supportedLocales,
                localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
                  AppLocalizations.delegate,
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                home: Directionality(
                  textDirection: TextDirection.rtl,
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      GuidedTourHoldingPreview(
                        asset: isAsset,
                        currency: 'USD',
                        anchorKey: anchor,
                      ),
                      GuidedTourOverlay(
                        session: const GuidedTourSession.inactive().start(
                          isAsset ? 2 : 3,
                        ),
                        anchorKey: anchor,
                        onNext: () {},
                        onPrevious: () {},
                        onSelectStep: (_) {},
                        onExit: () {},
                      ),
                    ],
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }

          // Tablet NavigationRail width: walk all 8 steps end-to-end
          tester.view.physicalSize = const Size(840, 900);
          tester.platformDispatcher.textScaleFactorTestValue = 1.0;
          SharedPreferences.setMockInitialValues(<String, Object>{
            'base_currency': 'USD',
          });
          final SharedPreferences tabletPrefs =
              await SharedPreferences.getInstance();
          final SettingsRepository tabletRepo = SettingsRepository(tabletPrefs);
          addTearDown(tabletRepo.dispose);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await tester.pumpWidget(
            AppScope(
              container: _TourTestContainer(tabletRepo),
              child: const OkanzoApp(),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(NavigationRail), findsOneWidget);
          await tester.tap(find.text('Start tour'));
          await tester.pumpAndSettle();
          for (int i = 0; i < AppGuidedTour.steps.length; i++) {
            expect(find.byType(GuidedTourOverlay), findsOneWidget);
            expect(find.text(AppGuidedTour.steps[i].title), findsOneWidget);
            expect(tester.takeException(), isNull);
            await tester.tap(
              find.text(i == AppGuidedTour.steps.length - 1 ? 'Done' : 'Next'),
            );
            await tester.pumpAndSettle();
          }
          expect(find.byType(GuidedTourOverlay), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    },
  );

  group('Settings Guided Tour retake entry points', () {
    testWidgets(
      'launches Guided Tour from top-level Settings card and from Settings -> About in localized UI',
      (WidgetTester tester) async {
        await repository.setLastSeenVersion(AppReleaseNotes.currentVersion);
        await repository.setGuidedTourSeen(true);

        await tester.pumpWidget(
          AppScope(
            container: _TourTestContainer(repository),
            child: const OkanzoApp(),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(GuidedTourOverlay), findsNothing);

        // Open Settings and launch from top-level Guided tour card
        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();
        expect(find.byType(SettingsScreen), findsOneWidget);
        expect(find.byType(ListTile), findsNWidgets(5));
        expect(
          find.byKey(const ValueKey<String>('settings-guided-tour-card')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey<String>('settings-guided-tour-card')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SettingsScreen), findsNothing);
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.byType(GuidedTourOverlay), findsOneWidget);
        expect(find.text('1 of 8'), findsOneWidget);

        await tester.tap(find.byTooltip('Exit tour'));
        await tester.pumpAndSettle();
        expect(find.byType(GuidedTourOverlay), findsNothing);

        // Switch to Spanish and launch from Settings -> About -> Guided tour
        await repository.setLanguage(AppLanguage.spanish);
        await tester.pumpAndSettle();
        const AppLocalizations es = AppLocalizations(Locale('es'));

        await tester.tap(find.byTooltip(es.text('Settings')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(es.text('About')));
        await tester.pumpAndSettle();

        final Finder tourRow = find.text(es.text('Guided tour'));
        await tester.scrollUntilVisible(
          tourRow,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(tourRow);
        await tester.pumpAndSettle();

        expect(find.byType(SettingsScreen), findsNothing);
        expect(find.byType(GuidedTourOverlay), findsOneWidget);
        expect(
          find.text(es.text(AppGuidedTour.steps.first.title)),
          findsOneWidget,
        );
      },
    );
  });
}
