import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
import 'package:okanzo/data/repository/portfolio_snapshot_repository.dart';
import 'package:okanzo/data/repository/settings_repository.dart';
import 'package:okanzo/di/app_container.dart';
import 'package:okanzo/domain/model/app_language.dart';
import 'package:okanzo/domain/model/app_theme.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/domain/model/guided_tour.dart';
import 'package:okanzo/domain/model/liability_type.dart';
import 'package:okanzo/domain/model/release_notes.dart';
import 'package:okanzo/domain/model/theme_mode.dart';
import 'package:okanzo/l10n/app_localizations.dart';
import 'package:okanzo/main.dart';
import 'package:okanzo/ui/components/form_components.dart';
import 'package:okanzo/ui/components/guided_tour_overlay.dart';
import 'package:okanzo/ui/components/guided_tour_previews.dart';
import 'package:okanzo/ui/components/guided_tour_welcome_dialog.dart';
import 'package:okanzo/ui/components/holding_editor_chrome.dart';
import 'package:okanzo/ui/components/net_worth_trend_card.dart';
import 'package:okanzo/ui/components/whats_new_dialog.dart';
import 'package:okanzo/ui/home/home_screen.dart';
import 'package:okanzo/ui/home/add_holding_button.dart';
import 'package:okanzo/ui/home/net_worth_card.dart';
import 'package:okanzo/ui/lock/lock_screen.dart';
import 'package:okanzo/ui/navigation/guided_tour_view_model.dart';
import 'package:okanzo/ui/portfolio/portfolio_screen.dart';
import 'package:okanzo/ui/settings/settings_screen.dart';
import 'package:okanzo/ui/statistics/statistics_screen.dart';
import 'package:okanzo/ui/theme/app_material.dart';
import 'package:okanzo/ui/theme/theme.dart';
import 'package:okanzo/util/app_lock_coordinator.dart';
import 'package:okanzo/util/result.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_biometric_authenticator.dart';
import 'helpers/fake_snapshot_repository.dart';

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
  DateTime Function() get clock => DateTime.now;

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
  final PortfolioSnapshotRepository snapshotRepository =
      FakeSnapshotRepository();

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

Finder _tourText(String text) => find.descendant(
  of: find.byType(GuidedTourOverlay),
  matching: find.text(text),
);

Rect _tourHighlight(WidgetTester tester) {
  final GuidedTourOverlay overlay = tester.widget(
    find.byType(GuidedTourOverlay),
  );
  return tester.getRect(find.byKey(overlay.anchorKey));
}

Rect _tourTip(WidgetTester tester) =>
    tester.getRect(find.byKey(const ValueKey<String>('guided-tour-card')));

Future<void> _selectTourStep(WidgetTester tester, int index) async {
  await tester.tap(
    find.byKey(const ValueKey<String>('guided-tour-step-picker')),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey<String>('guided-tour-step-dot-$index')));
  await tester.pump();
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

Future<List<Color>> _pixelsAt(
  WidgetTester tester,
  GlobalKey boundaryKey,
  List<Offset> points,
) async {
  final RenderRepaintBoundary boundary = tester
      .renderObject<RenderRepaintBoundary>(find.byKey(boundaryKey));
  final List<Color>? colors = await tester.runAsync(() async {
    final ui.Image image = await boundary.toImage();
    try {
      final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      expect(pixels, isNotNull);
      return <Color>[
        for (final Offset point in points)
          Color.fromARGB(
            pixels!.getUint8(
              (point.dy.floor() * image.width + point.dx.floor()) * 4 + 3,
            ),
            pixels.getUint8(
              (point.dy.floor() * image.width + point.dx.floor()) * 4,
            ),
            pixels.getUint8(
              (point.dy.floor() * image.width + point.dx.floor()) * 4 + 1,
            ),
            pixels.getUint8(
              (point.dy.floor() * image.width + point.dx.floor()) * 4 + 2,
            ),
          ),
      ];
    } finally {
      image.dispose();
    }
  });
  return colors!;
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
          'A quick look around, with sample data. Nothing you do here changes your portfolios.',
          'You can exit anytime or replay it later in Settings.',
          'Tap the page or Next to continue.',
          'Could not save tour progress. Please try again.',
          'Skip',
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
    testWidgets('reports when the welcome choice cannot be remembered', (
      WidgetTester tester,
    ) async {
      final SettingsRepository failing = SettingsRepository(
        _RejectingTourPrefs(),
      );
      addTearDown(failing.dispose);
      await tester.pumpWidget(
        AppScope(
          container: _TourTestContainer(failing),
          child: const OkanzoApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();

      expect(
        find.text('Could not save tour progress. Please try again.'),
        findsOneWidget,
      );
      expect(failing.current.guidedTourSeen, isFalse);
      expect(failing.current.lastSeenVersion, isNull);
    });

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

  group('Live Spotlight Guided Tour walkthrough, exit & zero idle overhead', () {
    testWidgets(
      'parent rebuilds and metrics do not signal readiness during a spotlight transition',
      (WidgetTester tester) async {
        final GlobalKey anchor = GlobalKey();
        int ready = 0;
        Widget scene(int step, {bool expanding = false}) => MaterialApp(
          home: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              Positioned(
                left: step == 0 ? 20 : 350,
                top: step == 0 ? 30 : 330,
                width: 140,
                height: 80,
                child: SizedBox(key: anchor),
              ),
              GuidedTourOverlay(
                session: const GuidedTourSession.inactive().start(step),
                anchorKey: anchor,
                onReady: () => ready++,
                trackTargetGeometry: expanding,
                onNext: () {},
                onPrevious: () {},
                onSelectStep: (_) {},
                onExit: () {},
              ),
            ],
          ),
        );
        await tester.pumpWidget(scene(0));
        await tester.pumpAndSettle();
        expect(ready, 1);
        await tester.pumpWidget(scene(1));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(ready, 1);

        await tester.pumpWidget(scene(1));
        await tester.pump(const Duration(milliseconds: 16));
        expect(ready, 1, reason: 'A parent rebuild must not settle the step');
        tester.binding.handleMetricsChanged();
        await tester.pump(const Duration(milliseconds: 16));
        expect(ready, 1, reason: 'Metrics must not settle the step');
        await tester.pumpAndSettle();
        expect(ready, 2);
        expect(tester.binding.hasScheduledFrame, isFalse);

        await tester.pumpWidget(scene(1, expanding: true));
        await tester.pump(const Duration(milliseconds: 80));
        await tester.pumpWidget(scene(0));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 360));
        await tester.pump();
        expect(ready, 3);
        expect(
          tester.binding.hasScheduledFrame,
          isFalse,
          reason: 'The previous step must not keep tracking geometry',
        );
      },
    );

    for (final int step in <int>[1, 4]) {
      testWidgets(
        'leaving expanding step ${step + 1} waits for the next spotlight to settle',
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
          await _selectTourStep(tester, step);
          await _waitForTapPreview(tester);
          await tester.pump(const Duration(milliseconds: 1320));
          await tester.pump(const Duration(milliseconds: 16));
          await tester.pump(const Duration(milliseconds: 80));
          expect(
            find.text(step == 1 ? 'An asset' : 'Apple Inc.'),
            findsOneWidget,
          );
          await tester.tap(find.text('Next'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(
            find.byKey(const ValueKey<String>('guided-tour-tap-preview')),
            findsNothing,
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey<String>('guided-tour-tap-preview')),
            findsOneWidget,
          );
          expect(tester.binding.hasScheduledFrame, isFalse);
        },
      );
    }

    testWidgets(
      'Net worth over time tour step keeps tip and Next button unobstructed across phone viewports with system bars and short wide windows',
      (WidgetTester tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);

        for (final ({Size size, FakeViewPadding insets, bool expectFullCard})
            scenario
            in const <
              ({Size size, FakeViewPadding insets, bool expectFullCard})
            >[
              (
                size: Size(390, 844),
                insets: FakeViewPadding.zero,
                expectFullCard: true,
              ),
              (
                size: Size(360, 740),
                insets: FakeViewPadding(top: 40, bottom: 48),
                expectFullCard: false,
              ),
              (
                size: Size(390, 780),
                insets: FakeViewPadding(top: 40, bottom: 48),
                expectFullCard: false,
              ),
              (
                size: Size(840, 550),
                insets: FakeViewPadding.zero,
                expectFullCard: false,
              ),
            ]) {
          tester.view.physicalSize = scenario.size;
          tester.view.padding = scenario.insets;
          tester.view.viewPadding = scenario.insets;
          SharedPreferences.setMockInitialValues(<String, Object>{
            'base_currency': 'USD',
          });
          final SharedPreferences prefs = await SharedPreferences.getInstance();
          final SettingsRepository repo = SettingsRepository(prefs);
          addTearDown(repo.dispose);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await tester.pumpWidget(
            AppScope(
              container: _TourTestContainer(repo),
              child: const OkanzoApp(),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Start tour'));
          await tester.pumpAndSettle();
          await _selectTourStep(tester, 5);
          await tester.pumpAndSettle();

          expect(find.byType(NetWorthTrendCard), findsOneWidget);
          expect(
            find.byKey(const ValueKey<String>('trend-inspect-date-pill')),
            findsOneWidget,
          );
          final Rect tip = _tourTip(tester);
          final Rect highlight = _tourHighlight(tester);
          expect(tip.overlaps(highlight), isFalse);
          final Finder primaryButton = find.byKey(
            const ValueKey<String>('guided-tour-primary'),
          );
          final Rect primaryRect = tester.getRect(primaryButton);
          expect(primaryRect.top, greaterThanOrEqualTo(tip.top));
          expect(primaryRect.bottom, lessThanOrEqualTo(tip.bottom));
          if (scenario.expectFullCard) {
            expect(
              highlight.height,
              greaterThanOrEqualTo(
                tester.getRect(find.byType(NetWorthTrendCard)).height - 1,
              ),
            );
          } else {
            expect(
              highlight.height,
              lessThan(tester.getRect(find.byType(NetWorthTrendCard)).height),
            );
          }
          await tester.tap(primaryButton);
          await tester.pumpAndSettle();
          expect(find.text('7 of 8'), findsOneWidget);
        }
      },
    );

    testWidgets(
      'OLED Dark lifts the Guided Tour coach card and pointer above true black',
      (WidgetTester tester) async {
        await repository.setAppearanceMode(AppThemeMode.oledDark);
        await tester.pumpWidget(
          AppScope(
            container: _TourTestContainer(repository),
            child: const OkanzoApp(),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Start tour'));
        await tester.pumpAndSettle();

        final BuildContext cardContext = tester.element(
          find.byKey(const ValueKey<String>('guided-tour-card')),
        );
        final Color expectedColor = Theme.of(cardContext)
            .colorScheme
            .surfaceContainerLow;
        expect(expectedColor, isNot(Colors.black));

        final Material card = tester.widget<Material>(
          find.byKey(const ValueKey<String>('guided-tour-card')),
        );
        expect(card.color, expectedColor);

        final DecoratedBox pointer = tester.widget<DecoratedBox>(
          find.byKey(const ValueKey<String>('guided-tour-pointer')),
        );
        expect((pointer.decoration as BoxDecoration).color, expectedColor);
      },
    );

    testWidgets('Statistics tap appears only after its spotlight settles', (
      WidgetTester tester,
    ) async {
      final GlobalKey anchor = GlobalKey();
      Widget scene(int step) => MaterialApp(
        home: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Positioned(
              left: step == 0 ? 20 : 350,
              top: step == 0 ? 30 : 330,
              width: 140,
              height: 80,
              child: SizedBox(key: anchor),
            ),
            GuidedTourOverlay(
              session: const GuidedTourSession.inactive().start(step),
              anchorKey: anchor,
              onNext: () {},
              onPrevious: () {},
              onSelectStep: (_) {},
              onExit: () {},
            ),
          ],
        ),
      );
      await tester.pumpWidget(scene(0));
      await tester.pumpAndSettle();
      await tester.pumpWidget(scene(5));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(
        find.byKey(const ValueKey<String>('guided-tour-tap-preview')),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('guided-tour-tap-preview')),
        findsOneWidget,
      );
    });

    for (final bool asset in <bool>[true, false]) {
      testWidgets(
        'large-text ${asset ? 'asset' : 'liability'} tap lands on Type, not between the fields',
        (WidgetTester tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(390, 844);
          tester.platformDispatcher.textScaleFactorTestValue = asset ? 1.8 : 2;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          if (!asset) await repository.setLanguage(AppLanguage.arabic);
          final AppLocalizations strings = AppLocalizations(
            Locale(asset ? 'en' : 'ar'),
          );
          await tester.pumpWidget(
            AppScope(
              container: _TourTestContainer(repository),
              child: const OkanzoApp(),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text(strings.text('Start tour')));
          await tester.pumpAndSettle();
          await _selectTourStep(tester, asset ? 2 : 3);
          await _waitForTapPreview(tester);
          final Finder typePicker = find.descendant(
            of: find.byType(GuidedTourHoldingPreview),
            matching: find.byWidgetPredicate(
              (Widget widget) =>
                  widget is PickerChip &&
                  widget.fieldLabel == strings.text('Type'),
            ),
          );
          final Rect control = tester.getRect(
            find.descendant(of: typePicker, matching: find.byType(InkWell)),
          );
          final Offset touch = tester.getCenter(
            find.byKey(const ValueKey<String>('guided-tour-tap-preview')),
          );
          expect(control.contains(touch), isTrue);
          await tester.pumpAndSettle();
        },
      );
    }

    testWidgets('overlapping privacy spotlights stay clear of the scrim', (
      WidgetTester tester,
    ) async {
      final GlobalKey anchor = GlobalKey();
      final GlobalKey tapAnchor = GlobalKey();
      final GlobalKey boundary = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: boundary,
            child: ColoredBox(
              color: Colors.white,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  Positioned(
                    left: 80,
                    top: 150,
                    width: 240,
                    height: 180,
                    child: SizedBox(key: anchor),
                  ),
                  Positioned(
                    left: 200,
                    top: 100,
                    width: 80,
                    height: 100,
                    child: SizedBox(key: tapAnchor),
                  ),
                  GuidedTourOverlay(
                    session: const GuidedTourSession.inactive().start(7),
                    anchorKey: anchor,
                    tapAnchorKey: tapAnchor,
                    onNext: () {},
                    onPrevious: () {},
                    onSelectStep: (_) {},
                    onExit: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final List<Color> pixels = await _pixelsAt(tester, boundary, <Offset>[
        const Offset(240, 180),
        const Offset(20, 20),
      ]);
      expect(pixels.first, Colors.white);
      expect(pixels.last, isNot(Colors.white));
    });

    testWidgets(
      'expanded Add holding keeps its shadow and rounded viewport with short large-text space',
      (WidgetTester tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 420);
        tester.platformDispatcher.textScaleFactorTestValue = 1.8;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final bool disabledShadows = debugDisableShadows;
        debugDisableShadows = false;
        try {
          final GlobalKey boundary = GlobalKey();
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                home: Scaffold(
                  backgroundColor: Colors.white,
                  body: Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: EdgeInsets.only(top: 100, bottom: 40, right: 24),
                      child: AddHoldingButton(
                        onAsset: () {},
                        onLiability: () {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          final Finder button = find.byKey(
            const ValueKey<String>('add-holding'),
          );
          final Rect anchor = tester.getRect(button);
          await tester.tap(button);
          await tester.pumpAndSettle();
          final Rect surface = tester.getRect(
            find.byKey(const ValueKey<String>('expanded-add-holding')),
          );
          expect(surface.top, greaterThanOrEqualTo(0));
          expect(surface.bottom, closeTo(anchor.bottom, 0.1));
          final List<Color> pixels = await _pixelsAt(tester, boundary, <Offset>[
            Offset(surface.center.dx, anchor.bottom + 3),
            Offset(surface.left - 20, anchor.bottom + 3),
          ]);
          expect(
            pixels.first.computeLuminance(),
            lessThan(pixels.last.computeLuminance()),
            reason: 'The elevated surface shadow must extend below its bounds',
          );
          await tester.ensureVisible(find.text('Close'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Close'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        } finally {
          debugDisableShadows = disabledShadows;
        }
      },
    );

    for (final bool asset in <bool>[true, false]) {
      testWidgets(
        'Liquid Glass tour ${asset ? 'asset' : 'liability'} preview obscures the underlying page',
        (WidgetTester tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(390, 844);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final GlobalKey boundaryKey = GlobalKey();
          await tester.pumpWidget(
            MaterialApp(
              theme: buildTheme(
                brightness: Brightness.light,
                appTheme: AppTheme.liquidGlass,
              ),
              localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
                AppLocalizations.delegate,
              ],
              home: RepaintBoundary(
                key: boundaryKey,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    const ColoredBox(color: Color(0xFFFF00FF)),
                    GuidedTourHoldingPreview(
                      asset: asset,
                      currency: 'USD',
                      anchorKey: GlobalKey(),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final RenderRepaintBoundary boundary = tester
              .renderObject<RenderRepaintBoundary>(find.byKey(boundaryKey));
          final Color? background = await tester.runAsync(() async {
            final ui.Image image = await boundary.toImage();
            try {
              final pixels = await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              );
              expect(pixels, isNotNull);
              final int offset = (300 * image.width + 8) * 4;
              return Color.fromARGB(
                pixels!.getUint8(offset + 3),
                pixels.getUint8(offset),
                pixels.getUint8(offset + 1),
                pixels.getUint8(offset + 2),
              );
            } finally {
              image.dispose();
            }
          });
          expect(background, isNot(const Color(0xFFFF00FF)));
          expect(background?.a, 1);
        },
      );
    }

    testWidgets(
      'tour asset preview uses the complete editor controls and pinned footer',
      (WidgetTester tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(
          AppScope(
            container: _TourTestContainer(repository),
            child: const OkanzoApp(),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Start tour'));
        await tester.pumpAndSettle();
        await _selectTourStep(tester, 2);
        await tester.pumpAndSettle();

        expect(find.byType(HoldingEditorHeading), findsOneWidget);
        expect(find.byType(HoldingEditorFooter), findsOneWidget);
        for (final String label in <String>[
          'Type',
          'Currency',
          'Exchange',
          'Company or Ticker',
          'Quantity',
          'Custom name (optional)',
        ]) {
          expect(find.text(label), findsOneWidget);
        }
        expect(find.text('AAPL / USD'), findsOneWidget);
        expect(find.text('US exchange'), findsOneWidget);
        expect(find.text('Fetch latest price'), findsOneWidget);
        final Rect footer = tester.getRect(find.byType(HoldingEditorFooter));
        final Rect fields = _tourHighlight(tester);
        final Finder preview = find.byType(GuidedTourHoldingPreview);
        final Rect appBar = tester.getRect(
          find.descendant(of: preview, matching: find.byType(AppBar)),
        );
        final Rect heading = tester.getRect(
          find.descendant(of: preview, matching: find.text('Add asset')),
        );
        expect(heading.top, greaterThanOrEqualTo(appBar.bottom));
        expect(footer.top, greaterThan(fields.bottom));
        expect(_tourTip(tester).overlaps(fields), isFalse);
        expect(tester.binding.hasScheduledFrame, isFalse);
      },
    );

    testWidgets(
      'sample portfolios show the same totals and viewing badges as the prototype',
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
        await _selectTourStep(tester, 6);
        await tester.pumpAndSettle();

        for (final String label in <String>[
          'Personal',
          'Family',
          'Business',
          'Viewing',
          'Default',
          '\$148,400',
          '\$56,730',
          '\$42,900',
        ]) {
          expect(find.text(label), findsOneWidget);
        }
        expect(find.textContaining('Assets \$162,900'), findsOneWidget);
        expect(find.textContaining('Liabilities \$14,500'), findsOneWidget);
        expect(find.text('4 assets · 1 liabilities'), findsOneWidget);
      },
    );

    testWidgets(
      'tour Add holding matches the real expanded button dimensions',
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
        await tester.tap(find.byKey(const ValueKey<String>('add-holding')));
        await tester.pumpAndSettle();
        final Size actualSize = tester.getSize(
          find.byKey(const ValueKey<String>('expanded-add-holding')),
        );
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('settings-guided-tour-card')),
        );
        await tester.pumpAndSettle();
        await _selectTourStep(tester, 1);
        await tester.pumpAndSettle();

        final Size previewSize = tester.getSize(
          find.byType(GuidedTourAddHoldingPreview),
        );
        expect(previewSize.width, closeTo(actualSize.width, 1));
        expect(previewSize.height, closeTo(actualSize.height, 1));
      },
    );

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
      'keeps Add holding collapsed while its spotlight is still settling',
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
        await _selectTourStep(tester, 1);
        await tester.pump(const Duration(seconds: 2));
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('An asset'), findsNothing);
        expect(
          find.descendant(
            of: find.byType(GuidedTourAddHoldingPreview),
            matching: find.text('Add holding'),
          ),
          findsOneWidget,
        );
        await tester.pumpAndSettle();
        expect(find.text('An asset'), findsOneWidget);
      },
    );

    testWidgets(
      'shows Add holding collapsed, then visibly morphs after the simulated tap',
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
        await _selectTourStep(tester, 1);
        await _waitForTapPreview(tester);
        await tester.pump(const Duration(milliseconds: 500));

        final Finder preview = find.byType(GuidedTourAddHoldingPreview);
        expect(
          find.descendant(of: preview, matching: find.text('Add holding')),
          findsOneWidget,
        );
        expect(find.text('An asset'), findsNothing);
        final Rect collapsed = tester.getRect(preview);
        expect(_tourTip(tester).overlaps(collapsed), isFalse);

        await tester.pump(const Duration(milliseconds: 820));
        await tester.pump(const Duration(milliseconds: 180));
        final Rect transitioning = tester.getRect(preview);
        await tester.pumpAndSettle();
        final Rect expanded = tester.getRect(preview);

        expect(find.text('An asset'), findsOneWidget);
        expect(find.text('A liability'), findsOneWidget);
        expect(transitioning.height, greaterThan(collapsed.height));
        expect(transitioning.height, lessThan(expanded.height));
        expect(expanded.width, greaterThan(collapsed.width));
        expect(_tourTip(tester).overlaps(expanded), isFalse);
        expect(tester.binding.hasScheduledFrame, isFalse);
      },
    );

    for (final bool asset in <bool>[true, false]) {
      testWidgets(
        'highlights Type and Currency rather than Save ${asset ? 'asset' : 'liability'}',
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
          await _selectTourStep(tester, asset ? 2 : 3);
          await tester.pumpAndSettle();

          final Rect highlight = _tourHighlight(tester);
          for (final String label in <String>['Type', 'Currency']) {
            final Rect field = tester.getRect(find.text(label));
            expect(
              highlight.intersect(field),
              field,
              reason: '$label $field must be inside $highlight',
            );
          }
          final Rect save = tester.getRect(
            find.text(asset ? 'Save asset' : 'Save liability'),
          );
          expect(highlight.overlaps(save), isFalse);
          expect(_tourTip(tester).overlaps(highlight), isFalse);
        },
      );
    }

    testWidgets(
      'keeps the collapsed category and revealed holdings inside the highlight',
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
        await _selectTourStep(tester, 4);
        await _waitForTapPreview(tester);
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.text('Apple Inc.'), findsNothing);
        final Rect collapsed = _tourHighlight(tester);
        await tester.pump(const Duration(milliseconds: 1600));
        await tester.pumpAndSettle();

        final Rect expanded = _tourHighlight(tester);
        expect(expanded.height, greaterThan(collapsed.height));
        for (final String holding in <String>[
          'Apple Inc.',
          'Global Index ETF',
        ]) {
          final Rect row = tester.getRect(find.text(holding));
          expect(expanded.contains(row.topLeft), isTrue);
          expect(expanded.contains(row.bottomRight), isTrue);
        }
        expect(_tourTip(tester).overlaps(expanded), isFalse);
        expect(tester.binding.hasScheduledFrame, isFalse);
      },
    );

    testWidgets(
      'shows the hidden net-worth tile without covering it with the tip',
      (WidgetTester tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(
          AppScope(
            container: _TourTestContainer(repository),
            child: const OkanzoApp(),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Start tour'));
        await tester.pumpAndSettle();
        await _selectTourStep(tester, 7);
        await tester.pumpAndSettle();

        expect(find.text('\$ ••••'), findsOneWidget);
        final Rect tile = tester.getRect(find.byType(NetWorthCard));
        expect(_tourTip(tester).overlaps(tile), isFalse);
        final Rect hiddenValue = tester.getRect(find.text('\$ ••••'));
        expect(_tourHighlight(tester).contains(hiddenValue.topLeft), isTrue);
        expect(
          _tourHighlight(tester).contains(hiddenValue.bottomRight),
          isTrue,
        );
        expect(repository.current.hideBalances, isFalse);
      },
    );

    testWidgets('tapping outside the tip advances without activating the app', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        AppScope(
          container: _TourTestContainer(repository),
          child: const OkanzoApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start tour'));
      await tester.pumpAndSettle();

      await tester.tap(find.text(AppGuidedTour.steps.first.description));
      await tester.pumpAndSettle();
      expect(find.text('1 of 8'), findsOneWidget);

      await tester.tapAt(const Offset(8, 100));
      await tester.pumpAndSettle();
      expect(find.text('2 of 8'), findsOneWidget);
      expect(find.byType(GuidedTourHoldingPreview), findsNothing);
      expect(repository.current.hideBalances, isFalse);
    });

    testWidgets(
      'uses the remaining short space rather than covering a wide highlight',
      (WidgetTester tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(500, 420);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final GlobalKey anchor = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  Positioned(
                    left: 20,
                    top: 60,
                    width: 460,
                    height: 220,
                    child: SizedBox(key: anchor),
                  ),
                  GuidedTourOverlay(
                    session: const GuidedTourSession.inactive().start(7),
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

        expect(
          _tourTip(tester).overlaps(tester.getRect(find.byKey(anchor))),
          isFalse,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('places the tip beside a tall target instead of covering it', (
      WidgetTester tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 620);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final GlobalKey anchor = GlobalKey();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Positioned(
                  left: 380,
                  top: 50,
                  width: 140,
                  height: 500,
                  child: SizedBox(key: anchor),
                ),
                GuidedTourOverlay(
                  session: const GuidedTourSession.inactive().start(),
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

      final Rect card = tester.getRect(
        find.byKey(const ValueKey<String>('guided-tour-card')),
      );
      final Rect target = tester.getRect(find.byKey(anchor));
      expect(card.overlaps(target), isFalse);
      expect(
        const Rect.fromLTWH(0, 0, 900, 620).contains(card.topLeft),
        isTrue,
      );
      expect(
        const Rect.fromLTWH(0, 0, 900, 620).contains(card.bottomRight),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'keeps the floating Add holding control clear of expanded tour holdings',
      (WidgetTester tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(
          AppScope(
            container: _TourTestContainer(repository),
            child: const OkanzoApp(),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Start tour'));
        await tester.pumpAndSettle();
        await _selectTourStep(tester, 4);
        await tester.pumpAndSettle();

        expect(find.text('Global Index ETF'), findsOneWidget);
        final Finder addHolding = find.byType(AddHoldingButton);
        if (addHolding.evaluate().isNotEmpty) {
          expect(
            _tourHighlight(tester).overlaps(tester.getRect(addHolding)),
            isFalse,
          );
        }
      },
    );

    testWidgets('preserves the Home filter after the privacy demo', (
      WidgetTester tester,
    ) async {
      await repository.setLastSeenVersion(AppReleaseNotes.currentVersion);
      await repository.setGuidedTourSeen(true);
      await tester.pumpWidget(
        AppScope(
          container: _TourTestContainer(
            repository,
            assets: const <AssetEntity>[
              AssetEntity(
                id: 11,
                portfolioId: 1,
                type: AssetType.cash,
                name: 'Real Checking',
                currency: 'USD',
                manualValue: 42000,
                createdAt: 0,
                updatedAt: 0,
              ),
            ],
          ),
          child: const OkanzoApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Filter holdings'));
      await tester.pumpAndSettle();
      final Finder filter = find.byKey(
        const ValueKey<String>('home-filter-input'),
      );
      await tester.enterText(filter, 'Checking');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('settings-guided-tour-card')),
      );
      await tester.pumpAndSettle();

      for (int i = 0; i < 7; i++) {
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
      }
      expect(find.text('8 of 8'), findsOneWidget);
      await tester.tap(find.byTooltip('Exit tour'));
      await tester.pumpAndSettle();

      expect(filter, findsOneWidget);
      expect(tester.widget<TextField>(filter).controller!.text, 'Checking');
      expect(find.text('Real Checking'), findsOneWidget);
      expect(find.text('Valuables'), findsNothing);
    });

    testWidgets('returns to the starting tab when the tour is skipped', (
      WidgetTester tester,
    ) async {
      await repository.setLastSeenVersion(AppReleaseNotes.currentVersion);
      await repository.setGuidedTourSeen(true);
      await tester.pumpWidget(
        AppScope(
          container: _TourTestContainer(repository),
          child: const OkanzoApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Statistics'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('settings-guided-tour-card')),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 of 8'), findsOneWidget);

      await tester.tap(find.byTooltip('Exit tour'));
      await tester.pumpAndSettle();
      expect(find.byType(GuidedTourOverlay), findsNothing);
      expect(find.byType(StatisticsScreen), findsOneWidget);
    });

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
        expect(_tourText('Net worth'), findsOneWidget);
        expect(find.text('\$148,400'), findsOneWidget);
        expect(find.text('No assets yet'), findsNothing);
        expect(find.text('Back'), findsNothing);

        // Step 2: Home - Expanded Add holding morph
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        expect(find.text('2 of 8'), findsOneWidget);
        expect(_tourText('Add holding'), findsOneWidget);
        expect(find.text('Close'), findsOneWidget);
        expect(find.text('Back'), findsOneWidget);

        // Step 3: Add Asset window preview (Apple Inc., 12 × $225 = $2,700 + Save asset)
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        expect(find.text('3 of 8'), findsOneWidget);
        expect(find.byType(GuidedTourHoldingPreview), findsOneWidget);
        expect(_tourText('Add asset'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(GuidedTourHoldingPreview),
            matching: find.text('Add asset'),
          ),
          findsOneWidget,
        );
        expect(find.text('Apple Inc.'), findsOneWidget);
        expect(find.text('12 × \$225'), findsOneWidget);
        expect(find.text('\$2,700'), findsOneWidget);
        expect(find.text('Save asset'), findsOneWidget);

        // Step 4: Add Liability window preview (Home Loan, Currency, $14,500 above Save liability)
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        expect(find.text('4 of 8'), findsOneWidget);
        expect(find.byType(GuidedTourHoldingPreview), findsOneWidget);
        expect(_tourText('Add liability'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(GuidedTourHoldingPreview),
            matching: find.text('Add liability'),
          ),
          findsOneWidget,
        );
        expect(find.text('Currency'), findsOneWidget);
        expect(find.text('Home Loan'), findsOneWidget);
        expect(find.text('Save liability'), findsOneWidget);

        // Step 5: Home - Categories populated with sample Stock, Valuables, Cash
        await tester.tap(find.text('Next'));
        await tester.pump();
        expect(find.text('Apple Inc.'), findsNothing);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(find.text('5 of 8'), findsOneWidget);
        expect(find.byType(GuidedTourHoldingPreview), findsNothing);
        expect(_tourText('What you own'), findsOneWidget);
        expect(find.text('Valuables'), findsOneWidget);
        expect(find.text('Apple Inc.'), findsOneWidget);

        // Step 6: Net worth history shows the sample portfolio growth trend
        // curve and demonstrates pinning a historical snapshot on the curve.
        await tester.tap(find.text('Next'));
        await tester.pump();
        await _waitForTapPreview(tester);
        expect(find.text('6 of 8'), findsOneWidget);
        expect(find.byType(StatisticsScreen), findsOneWidget);
        expect(find.byType(NetWorthTrendCard), findsOneWidget);
        expect(_tourText('Net worth history'), findsOneWidget);
        expect(find.text('Past 3M · 10 saved'), findsOneWidget);
        expect(find.text('\$148,400'), findsOneWidget);
        expect(find.text('No history yet'), findsNothing);
        final Rect trendCanvas = tester.getRect(
          find.byKey(const ValueKey<String>('trend-chart-canvas')),
        );
        final Offset trendTap = tester.getCenter(
          find.byKey(const ValueKey<String>('guided-tour-tap-preview')),
        );
        expect(trendCanvas.contains(trendTap), isTrue);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('trend-inspect-date-pill')),
          findsOneWidget,
        );
        expect(find.text('Latest'), findsOneWidget);
        expect(find.text('\$139,400'), findsOneWidget);
        expect(_tourTip(tester).overlaps(_tourHighlight(tester)), isFalse);

        // Back returns to Step 5 on Home
        await tester.tap(find.text('Back'));
        await tester.pumpAndSettle();
        expect(find.text('5 of 8'), findsOneWidget);
        expect(find.byType(StatisticsScreen), findsNothing);

        // Choose Step 7 from the compact progress menu.
        await tester.tap(find.text('5 of 8'));
        await tester.pumpAndSettle();
        expect(find.byType(PopupMenuItem<int>), findsNWidgets(8));
        await tester.tap(
          find.byKey(const ValueKey<String>('guided-tour-step-dot-6')),
        );
        await tester.pumpAndSettle();
        expect(find.text('7 of 8'), findsOneWidget);
        expect(find.byType(PortfolioScreen), findsOneWidget);
        expect(_tourText('Your portfolios'), findsOneWidget);
        expect(find.text('Family'), findsOneWidget);

        // Step 8: Home - Privacy & Settings demonstrates live Hide Balances masking ($ ••••)
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        expect(find.text('8 of 8'), findsOneWidget);
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(_tourText('Hide balances'), findsOneWidget);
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
          _tourText(ar.text(AppGuidedTour.steps[1].title)),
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
            _tourText(ar.text(AppGuidedTour.steps[i].title)),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          if (i > 0) {
            final RenderParagraph back = tester.renderObject(
              _tourText(ar.text('Back')),
            );
            expect(back.didExceedMaxLines, isFalse);
          }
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
          expect(_tourText(AppGuidedTour.steps[i].title), findsOneWidget);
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
  });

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
        final Finder tourCard = find.byKey(
          const ValueKey<String>('settings-guided-tour-card'),
        );
        expect(tourCard, findsOneWidget);
        expect(tester.widget(tourCard), isA<AppCard>());
        expect(
          find.descendant(of: tourCard, matching: find.byType(AppSurface)),
          findsOneWidget,
        );

        await tester.tap(tourCard);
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
          _tourText(es.text(AppGuidedTour.steps.first.title)),
          findsOneWidget,
        );
      },
    );
  });
}
