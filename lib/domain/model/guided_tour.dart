import 'release_notes.dart';

/// Identifies which live shell target a [GuidedTourStep] highlights.
enum GuidedTourTarget {
  netWorth,
  addHolding,
  assetEditor,
  liabilityEditor,
  categories,
  statistics,
  portfolios,
  privacyAndSettings,
}

/// Top-level shell or preview surface where a [GuidedTourStep] takes place.
enum GuidedTourDestination {
  home,
  assetEditor,
  liabilityEditor,
  statistics,
  portfolios,
}

/// Startup prompt selected once `AppLockGate` is unlocked.
enum StartupPrompt { none, deferredBehindLock, guidedTourWelcome, whatsNew }

class GuidedTourStep {
  const GuidedTourStep({
    required this.target,
    required this.destination,
    required this.icon,
    required this.title,
    required this.description,
  });

  final GuidedTourTarget target;
  final GuidedTourDestination destination;
  final ReleaseHighlightIcon icon;
  final String title;
  final String description;
}

/// Immutable pure-Dart state for a Guided Tour session.
class GuidedTourSession {
  const GuidedTourSession({required this.isActive, required this.stepIndex});

  const GuidedTourSession.inactive() : isActive = false, stepIndex = 0;

  final bool isActive;
  final int stepIndex;

  List<GuidedTourStep> get steps => AppGuidedTour.steps;
  GuidedTourStep get currentStep => steps[stepIndex];
  bool get isFirstStep => stepIndex == 0;
  bool get isLastStep => stepIndex == steps.length - 1;

  GuidedTourSession start([int initialStep = 0]) {
    final int clamped = initialStep.clamp(0, steps.length - 1);
    return GuidedTourSession(isActive: true, stepIndex: clamped);
  }

  GuidedTourSession next() {
    if (!isActive) return this;
    if (isLastStep) return const GuidedTourSession.inactive();
    return GuidedTourSession(isActive: true, stepIndex: stepIndex + 1);
  }

  GuidedTourSession previous() {
    if (!isActive || stepIndex <= 0) return this;
    return GuidedTourSession(isActive: true, stepIndex: stepIndex - 1);
  }

  GuidedTourSession goToStep(int index) {
    if (!isActive) return this;
    final int clamped = index.clamp(0, steps.length - 1);
    return GuidedTourSession(isActive: true, stepIndex: clamped);
  }

  GuidedTourSession stop() =>
      isActive ? const GuidedTourSession.inactive() : this;

  @override
  bool operator ==(Object other) =>
      other is GuidedTourSession &&
      other.isActive == isActive &&
      other.stepIndex == stepIndex;

  @override
  int get hashCode => Object.hash(isActive, stepIndex);
}

/// Pure domain definition of Okanzo's Guided Tour steps and startup prompt
/// selection rules.
class AppGuidedTour {
  const AppGuidedTour._();

  static const List<GuidedTourStep> steps = <GuidedTourStep>[
    GuidedTourStep(
      target: GuidedTourTarget.netWorth,
      destination: GuidedTourDestination.home,
      icon: ReleaseHighlightIcon.currency,
      title: 'Net worth',
      description: 'What you own, minus what you owe, in one currency. Your data stays on this device.',
    ),
    GuidedTourStep(
      target: GuidedTourTarget.addHolding,
      destination: GuidedTourDestination.home,
      icon: ReleaseHighlightIcon.assets,
      title: 'Add holding',
      description: 'Tap + to add anything you own or owe. Asset or liability is detected from the type.',
    ),
    GuidedTourStep(
      target: GuidedTourTarget.assetEditor,
      destination: GuidedTourDestination.assetEditor,
      icon: ReleaseHighlightIcon.exchanges,
      title: 'Add asset',
      description: 'Choose a type and add a value or quantity. Live quotes are optional.',
    ),
    GuidedTourStep(
      target: GuidedTourTarget.liabilityEditor,
      destination: GuidedTourDestination.liabilityEditor,
      icon: ReleaseHighlightIcon.liabilities,
      title: 'Add liability',
      description: 'Enter what you still owe, not the original loan amount. Save to update your net worth.',
    ),
    GuidedTourStep(
      target: GuidedTourTarget.categories,
      destination: GuidedTourDestination.home,
      icon: ReleaseHighlightIcon.theme,
      title: 'What you own',
      description: 'Tap a category to see its holdings. Switch to Liabilities to see what you owe.',
    ),
    GuidedTourStep(
      target: GuidedTourTarget.statistics,
      destination: GuidedTourDestination.statistics,
      icon: ReleaseHighlightIcon.statistics,
      title: 'Net worth history',
      description: 'See how your portfolio changes over time, stored privately on this device. Drag or tap the curve to inspect past dates.',
    ),
    GuidedTourStep(
      target: GuidedTourTarget.portfolios,
      destination: GuidedTourDestination.portfolios,
      icon: ReleaseHighlightIcon.portfolio,
      title: 'Your portfolios',
      description: 'Keep goals separate with portfolios. Pick a default, or switch from the top bar.',
    ),
    GuidedTourStep(
      target: GuidedTourTarget.privacyAndSettings,
      destination: GuidedTourDestination.home,
      icon: ReleaseHighlightIcon.security,
      title: 'Hide balances',
      description: 'Tap the eye to hide balances. Settings has app lock, encrypted backups, and this tour.',
    ),
  ];

  static StartupPrompt resolveStartupPrompt({
    required bool appLocked,
    required String? lastSeenVersion,
    required bool guidedTourSeen,
    String installedVersion = AppReleaseNotes.currentVersion,
    List<ReleaseNotes> releases = AppReleaseNotes.all,
  }) {
    if (appLocked) return StartupPrompt.deferredBehindLock;
    final bool hasSeenVersion =
        lastSeenVersion != null && lastSeenVersion.trim().isNotEmpty;
    if (!hasSeenVersion && !guidedTourSeen) {
      return StartupPrompt.guidedTourWelcome;
    }
    if (AppReleaseNotes.shouldShowWhatsNew(
      lastSeenVersion: lastSeenVersion,
      installedVersion: installedVersion,
      releases: releases,
    )) {
      return StartupPrompt.whatsNew;
    }
    return StartupPrompt.none;
  }
}
