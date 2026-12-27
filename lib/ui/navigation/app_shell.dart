import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/repository/settings_repository.dart';
import '../../di/app_container.dart';
import '../../domain/model/guided_tour.dart';
import '../../domain/model/holding_type.dart';
import '../../domain/model/liability_type.dart';
import '../../domain/model/release_notes.dart';
import '../../l10n/app_localizations.dart';
import '../asset/asset_edit_screen.dart';
import '../components/okanzo_brand.dart';
import '../components/guided_tour_overlay.dart';
import '../components/guided_tour_previews.dart';
import '../components/guided_tour_welcome_dialog.dart';
import '../components/whats_new_dialog.dart';
import '../holding/holding_create_screen.dart';
import '../home/home_screen.dart';
import '../liability/liability_edit_screen.dart';
import '../portfolio/portfolio_screen.dart';
import '../settings/settings_screen.dart';
import '../statistics/statistics_screen.dart';
import '../theme/app_material.dart';
import '../theme/app_style.dart';
import '../theme/motion.dart';
import 'guided_tour_sample_data.dart';
import 'guided_tour_view_model.dart';

/// Top-level destinations shown in the bottom bar / navigation rail.
enum TopLevelDestination {
  home('Home', Icons.home, Icons.home_outlined),
  statistics('Statistics', Icons.pie_chart, Icons.pie_chart_outline),
  portfolios('Portfolios', Icons.folder, Icons.folder_outlined);

  const TopLevelDestination(this.label, this.selectedIcon, this.unselectedIcon);

  final String label;
  final IconData selectedIcon;
  final IconData unselectedIcon;
}

/// Adaptive shell: a navigation bar on compact widths and a navigation rail
/// from medium widths up, hosting the three top-level destinations.
class AppShell extends StatefulWidget {
  const AppShell({
    this.installedVersion = AppReleaseNotes.currentVersion,
    super.key,
  });

  final String installedVersion;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;
  bool _startupPromptHandled = false;
  bool _startupPromptScheduled = false;
  bool _appLockListening = false;
  AppContainer? _container;
  final GuidedTourViewModel _tourViewModel = GuidedTourViewModel();
  final GuidedTourAnchors _tourAnchors = GuidedTourAnchors();
  int? _tourReturnIndex;
  Timer? _tourDemoTimer;
  bool _demoActed = false;

  @override
  void initState() {
    super.initState();
    _tourViewModel.addListener(_onTourChanged);
  }

  @override
  void dispose() {
    _tourDemoTimer?.cancel();
    if (_appLockListening) {
      _container?.appLock.removeListener(_scheduleStartupPromptIfNeeded);
    }
    _tourViewModel.removeListener(_onTourChanged);
    _tourViewModel.dispose();
    super.dispose();
  }

  void _onTourChanged() {
    if (!mounted) return;
    _tourDemoTimer?.cancel();
    _tourDemoTimer = null;
    setState(() {
      if (!_tourViewModel.isActive) {
        final int? returnIndex = _tourReturnIndex;
        if (returnIndex != null) _index = returnIndex;
        _tourReturnIndex = null;
        _demoActed = false;
        return;
      }
      _tourReturnIndex ??= _index;
      _demoActed = MediaQuery.disableAnimationsOf(context);
      switch (_tourViewModel.currentStep.destination) {
        case GuidedTourDestination.home:
        case GuidedTourDestination.assetEditor:
        case GuidedTourDestination.liabilityEditor:
          _index = TopLevelDestination.home.index;
        case GuidedTourDestination.statistics:
          _index = TopLevelDestination.statistics.index;
        case GuidedTourDestination.portfolios:
          _index = TopLevelDestination.portfolios.index;
      }
    });
  }

  void _startTourDemo() {
    if (!mounted ||
        !_tourViewModel.isActive ||
        _demoActed ||
        _tourDemoTimer != null ||
        MediaQuery.disableAnimationsOf(context)) {
      return;
    }
    final GuidedTourTarget target = _tourViewModel.currentStep.target;
    if (target != GuidedTourTarget.categories &&
        target != GuidedTourTarget.statistics &&
        target != GuidedTourTarget.privacyAndSettings) {
      return;
    }
    _tourDemoTimer = Timer(
      Duration(
        milliseconds: target == GuidedTourTarget.statistics ? 720 : 1320,
      ),
      () {
        if (!mounted ||
            !_tourViewModel.isActive ||
            _tourViewModel.currentStep.target != target) {
          return;
        }
        setState(() {
          _demoActed = true;
          _tourDemoTimer = null;
        });
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppContainer nextContainer = AppScope.of(context);
    if (_container != nextContainer) {
      if (_appLockListening) {
        _container?.appLock.removeListener(_scheduleStartupPromptIfNeeded);
        _appLockListening = false;
      }
      _container = nextContainer;
    }
    if (!_appLockListening &&
        _container!.settingsRepository.current.appLockEnabled) {
      _container!.appLock.addListener(_scheduleStartupPromptIfNeeded);
      _appLockListening = true;
    }
    _scheduleStartupPromptIfNeeded();
  }

  @override
  void didUpdateWidget(AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.installedVersion != widget.installedVersion) {
      _startupPromptHandled = false;
      _scheduleStartupPromptIfNeeded();
    }
  }

  StartupPrompt _currentStartupPrompt(AppContainer container) {
    final AppSettings current = container.settingsRepository.current;
    return AppGuidedTour.resolveStartupPrompt(
      appLocked: current.appLockEnabled && !container.appLock.unlocked,
      lastSeenVersion: current.lastSeenVersion,
      guidedTourSeen: current.guidedTourSeen,
      installedVersion: widget.installedVersion,
    );
  }

  void _scheduleStartupPromptIfNeeded() {
    if (!mounted || _startupPromptHandled || _startupPromptScheduled) return;
    final AppContainer? container = _container;
    if (container == null) return;
    final StartupPrompt prompt = _currentStartupPrompt(container);
    if (prompt == StartupPrompt.deferredBehindLock) return;
    if (prompt == StartupPrompt.none) {
      _startupPromptHandled = true;
      return;
    }
    _startupPromptScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startupPromptScheduled = false;
      unawaited(_presentStartupPrompt());
    });
  }

  Future<void> _presentStartupPrompt() async {
    if (!mounted || _startupPromptHandled) return;
    final AppContainer? container = _container;
    if (container == null) return;
    final StartupPrompt prompt = _currentStartupPrompt(container);
    if (prompt == StartupPrompt.deferredBehindLock) return;
    _startupPromptHandled = true;
    final SettingsRepository settingsRepository = container.settingsRepository;
    final String version = widget.installedVersion;
    if (prompt == StartupPrompt.guidedTourWelcome) {
      final GuidedTourWelcomeChoice? choice = await showGuidedTourWelcomeDialog(
        context,
      );
      await _persistTourAndVersionSeen(settingsRepository, version);
      if (!mounted) return;
      if (choice == GuidedTourWelcomeChoice.startTour) {
        _tourViewModel.start();
      }
      return;
    }
    if (prompt == StartupPrompt.whatsNew) {
      final ReleaseNotes? release = AppReleaseNotes.forVersion(version);
      if (release == null) return;
      await showWhatsNewDialog(
        context,
        releaseNotes: release,
        onTakeTour: _tourViewModel.start,
      );
      await _persistTourAndVersionSeen(settingsRepository, release.version);
    }
  }

  Future<void> _persistTourAndVersionSeen(
    SettingsRepository settingsRepository,
    String version,
  ) async {
    try {
      await settingsRepository.setGuidedTourSeen(true);
      if (version.trim().isNotEmpty) {
        await settingsRepository.setLastSeenVersion(version);
      }
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not save tour progress. Please try again.'.tr(context),
          ),
        ),
      );
    }
  }

  void _select(int index) {
    if (index != _index) setState(() => _index = index);
  }

  Future<HoldingKind?> _openHoldingCreator(
    int portfolioId, {
    required HoldingType initialType,
    ValueChanged<HoldingKind>? onHoldingSaved,
  }) {
    return Navigator.of(context).push<HoldingKind>(
      MaterialPageRoute<HoldingKind>(
        builder: (_) => HoldingCreateScreen(
          portfolioId: portfolioId,
          initialType: initialType,
          onHoldingSaved: onHoldingSaved,
        ),
      ),
    );
  }

  void _openAssetEditor(int portfolioId, int assetId) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => assetId == 0
            ? HoldingCreateScreen(portfolioId: portfolioId)
            : AssetEditScreen(portfolioId: portfolioId, assetId: assetId),
      ),
    );
  }

  void _openLiabilityEditor(int portfolioId, int liabilityId) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => liabilityId == 0
            ? HoldingCreateScreen(
                portfolioId: portfolioId,
                initialType: const HoldingType.liability(LiabilityType.loan),
              )
            : LiabilityEditScreen(
                portfolioId: portfolioId,
                liabilityId: liabilityId,
              ),
      ),
    );
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext settingsContext) => SettingsScreen(
          onClose: () => Navigator.of(settingsContext).pop(),
          onStartGuidedTour: () {
            Navigator.of(settingsContext).pop();
            _tourViewModel.start();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool useRail = MediaQuery.sizeOf(context).width >= 600;
    Widget navigationSurface({required Widget child}) =>
        AppStyle.of(context).isOledDark
        ? child
        : AppSurface(radius: 0, control: true, child: child);
    final bool tourActive = _tourViewModel.isActive;
    final String baseCurrency = AppScope.of(context)
        .settingsRepository
        .current
        .baseCurrency;
    final GuidedTourDestination? tourDest = tourActive
        ? _tourViewModel.currentStep.destination
        : null;
    final GuidedTourTarget? tourTarget = tourActive
        ? _tourViewModel.currentStep.target
        : null;
    final bool showEditorPreview =
        tourDest == GuidedTourDestination.assetEditor ||
        tourDest == GuidedTourDestination.liabilityEditor;
    final bool reducedMotion = MediaQuery.disableAnimationsOf(context);
    final bool demonstrated = _demoActed || reducedMotion;

    Widget buildHome() => HomeScreen(
      onCreateHolding: _openHoldingCreator,
      onOpenAssetEditor: _openAssetEditor,
      onOpenLiabilityEditor: _openLiabilityEditor,
      onManagePortfolios: () => _select(TopLevelDestination.portfolios.index),
      onOpenSettings: _openSettings,
      onOpenStatistics: () => _select(TopLevelDestination.statistics.index),
      showBrandMark: !useRail,
      tourConfig: !tourActive
          ? null
          : HomeTourConfig(
              keys: _tourAnchors.home,
              previewState: GuidedTourSampleData.homeState(
                baseCurrency,
                hideBalances:
                    tourTarget == GuidedTourTarget.privacyAndSettings &&
                    demonstrated,
              ),
              animatePreviewTotals: tourTarget == GuidedTourTarget.netWorth,
              showAddHoldingPreview: tourTarget == GuidedTourTarget.addHolding,
              expandSampleCategory:
                  tourTarget == GuidedTourTarget.categories && demonstrated,
            ),
    );

    final Widget body = ClipRect(
      child: DirectionalAxisTransition(
        index: _index,
        child: IndexedStack(
          index: _index,
          children: <Widget>[
            buildHome(),
            _index == TopLevelDestination.statistics.index
                ? StatisticsScreen(
                    onOpenSettings: _openSettings,
                    showcaseTourKey: tourActive
                        ? _tourAnchors.statistics
                        : null,
                    plotTourKey: tourActive
                        ? _tourAnchors.statisticsPlot
                        : null,
                    previewState: tourActive
                        ? GuidedTourSampleData.statisticsState(baseCurrency)
                        : null,
                    previewSelectedIndex: demonstrated
                        ? GuidedTourSampleData.highlightedTrendIndex
                        : null,
                  )
                : const SizedBox.shrink(),
            _index == TopLevelDestination.portfolios.index
                ? PortfolioScreen(
                    onOpenSettings: _openSettings,
                    portfolioListTourKey: tourActive
                        ? _tourAnchors.portfolios
                        : null,
                    previewRows: tourActive
                        ? GuidedTourSampleData.portfolioRows(baseCurrency)
                        : null,
                  )
                : const SizedBox.shrink(),
          ],
        ),
      ),
    );

    final Widget scaffold = Scaffold(
      body: Row(
        children: <Widget>[
          if (useRail) ...<Widget>[
            navigationSurface(
              child: NavigationRail(
                selectedIndex: _index,
                onDestinationSelected: _select,
                labelType: NavigationRailLabelType.all,
                scrollable: true,
                leading: Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const OkanzoMark(
                        key: ValueKey<String>('rail-brand-mark'),
                        size: 32,
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: 40,
                        child: Divider(
                          height: 1,
                          thickness: 0.5,
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                destinations: <NavigationRailDestination>[
                  for (final TopLevelDestination destination
                      in TopLevelDestination.values)
                    NavigationRailDestination(
                      icon: Icon(destination.unselectedIcon),
                      selectedIcon: Icon(destination.selectedIcon),
                      label: Text(destination.label.tr(context)),
                    ),
                ],
              ),
            ),
            const VerticalDivider(width: 1, thickness: 1),
          ],
          Expanded(key: const ValueKey<String>('shell-body'), child: body),
        ],
      ),
      bottomNavigationBar: useRail
          ? null
          : navigationSurface(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                      width: 0.5,
                    ),
                  ),
                ),
                child: NavigationBar(
                  selectedIndex: _index,
                  onDestinationSelected: _select,
                  destinations: <Widget>[
                    for (final TopLevelDestination destination
                        in TopLevelDestination.values)
                      NavigationDestination(
                        icon: Icon(destination.unselectedIcon),
                        selectedIcon: Icon(destination.selectedIcon),
                        label: destination.label.tr(context),
                      ),
                  ],
                ),
              ),
            ),
    );

    return PopScope(
      canPop: !tourActive,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop && tourActive) _tourViewModel.stop();
      },
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          IgnorePointer(
            ignoring: tourActive,
            child: ExcludeFocus(
              excluding: tourActive,
              child: ExcludeSemantics(excluding: tourActive, child: scaffold),
            ),
          ),
          if (showEditorPreview)
            IgnorePointer(
              child: ExcludeFocus(
                child: ExcludeSemantics(
                  child: GuidedTourHoldingPreview(
                    asset: tourDest == GuidedTourDestination.assetEditor,
                    currency: baseCurrency,
                    anchorKey: tourDest == GuidedTourDestination.assetEditor
                        ? _tourAnchors.assetEditor
                        : _tourAnchors.liabilityEditor,
                    tapAnchorKey: tourDest == GuidedTourDestination.assetEditor
                        ? _tourAnchors.assetType
                        : _tourAnchors.liabilityType,
                  ),
                ),
              ),
            ),
          if (tourActive)
            GuidedTourOverlay(
              session: _tourViewModel.session,
              anchorKey: _tourAnchors.keyFor(_tourViewModel.currentStep.target),
              tapAnchorKey: _tourAnchors.tapKeyFor(
                _tourViewModel.currentStep.target,
              ),
              trackTargetGeometry:
                  demonstrated && tourTarget == GuidedTourTarget.categories,
              onReady: _startTourDemo,
              onNext: _tourViewModel.next,
              onPrevious: _tourViewModel.previous,
              onSelectStep: _tourViewModel.goToStep,
              onExit: _tourViewModel.stop,
            ),
        ],
      ),
    );
  }
}
