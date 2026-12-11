import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/repository/settings_repository.dart';
import '../../di/app_container.dart';
import '../../domain/model/release_notes.dart';
import '../../l10n/app_localizations.dart';
import '../asset/asset_edit_screen.dart';
import '../components/okanzo_brand.dart';
import '../components/whats_new_dialog.dart';
import '../components/holding_create_screen.dart';
import '../home/home_screen.dart';
import '../liability/liability_edit_screen.dart';
import '../portfolio/portfolio_screen.dart';
import '../settings/settings_screen.dart';
import '../statistics/statistics_screen.dart';
import '../theme/app_material.dart';
import '../theme/app_style.dart';
import '../theme/motion.dart';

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
  bool _whatsNewChecked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scheduleWhatsNewIfNeeded();
  }

  @override
  void didUpdateWidget(AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.installedVersion != widget.installedVersion) {
      _whatsNewChecked = false;
      _scheduleWhatsNewIfNeeded();
    }
  }

  void _scheduleWhatsNewIfNeeded() {
    if (_whatsNewChecked) return;
    _whatsNewChecked = true;
    final SettingsRepository settingsRepository = AppScope.of(context)
        .settingsRepository;
    final String version = widget.installedVersion;
    if (!AppReleaseNotes.shouldShowWhatsNew(
      lastSeenVersion: settingsRepository.current.lastSeenVersion,
      installedVersion: version,
    )) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_presentWhatsNew(settingsRepository, version));
    });
  }

  Future<void> _presentWhatsNew(
    SettingsRepository settingsRepository,
    String version,
  ) async {
    if (!mounted) return;
    if (!AppReleaseNotes.shouldShowWhatsNew(
      lastSeenVersion: settingsRepository.current.lastSeenVersion,
      installedVersion: version,
    )) {
      return;
    }
    final ReleaseNotes? release = AppReleaseNotes.forVersion(version);
    if (release == null) return;
    await showWhatsNewDialog(context, releaseNotes: release);
    try {
      await settingsRepository.setLastSeenVersion(release.version);
    } on Object {
      // Ignore storage errors so startup remains non-fatal.
    }
  }

  void _select(int index) {
    if (index != _index) setState(() => _index = index);
  }

  void _openAssetEditor(int portfolioId, int assetId) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => assetId == 0
            ? HoldingCreateScreen(portfolioId: portfolioId, asset: true)
            : AssetEditScreen(portfolioId: portfolioId, assetId: assetId),
      ),
    );
  }

  void _openLiabilityEditor(int portfolioId, int liabilityId) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => liabilityId == 0
            ? HoldingCreateScreen(portfolioId: portfolioId, asset: false)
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
        builder: (BuildContext context) =>
            SettingsScreen(onClose: () => Navigator.of(context).pop()),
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
    final Widget body = ClipRect(
      child: MotionEntrance(
        trigger: _index,
        child: IndexedStack(
          index: _index,
          children: <Widget>[
            HomeScreen(
              onOpenAssetEditor: _openAssetEditor,
              onOpenLiabilityEditor: _openLiabilityEditor,
              onManagePortfolios: () =>
                  _select(TopLevelDestination.portfolios.index),
              onOpenSettings: _openSettings,
              onOpenStatistics: () =>
                  _select(TopLevelDestination.statistics.index),
              showBrandMark: !useRail,
            ),
            _index == TopLevelDestination.statistics.index
                ? StatisticsScreen(onOpenSettings: _openSettings)
                : const SizedBox.shrink(),
            _index == TopLevelDestination.portfolios.index
                ? PortfolioScreen(onOpenSettings: _openSettings)
                : const SizedBox.shrink(),
          ],
        ),
      ),
    );

    return Scaffold(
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
  }
}
