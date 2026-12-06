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
      title: 'Your private net-worth picture',
      description: 'Okanzo totals everything you own minus everything you owe in your base currency — encrypted on your device with no accounts or cloud.',
    ),
    GuidedTourStep(
      target: GuidedTourTarget.addHolding,
      destination: GuidedTourDestination.home,
      icon: ReleaseHighlightIcon.assets,
      title: 'Add assets & liabilities fast',
      description: 'Tap Add holding anytime to record an asset you own or a liability you owe without losing your place.',
    ),
    GuidedTourStep(
      target: GuidedTourTarget.assetEditor,
      destination: GuidedTourDestination.assetEditor,
      icon: ReleaseHighlightIcon.exchanges,
      title: 'Live quotes, Valuables & appraisals',
      description: 'Choose a type and currency, search global stocks, ETFs or crypto for live quotes, or value precious metals by weight and purity — offline manual entry always works.',
    ),
    GuidedTourStep(
      target: GuidedTourTarget.liabilityEditor,
      destination: GuidedTourDestination.liabilityEditor,
      icon: ReleaseHighlightIcon.liabilities,
      title: 'Track loans, cards & obligations',
      description: 'Switch to Liability in one tap without losing an asset draft. Enter loans, mortgages or cards and see the outstanding amount above Save.',
    ),
    GuidedTourStep(
      target: GuidedTourTarget.categories,
      destination: GuidedTourDestination.home,
      icon: ReleaseHighlightIcon.theme,
      title: 'Organize what you own and owe',
      description: 'Switch between Assets and Liabilities, expand categories to inspect or edit holdings, and drag or sort categories your way.',
    ),
    GuidedTourStep(
      target: GuidedTourTarget.statistics,
      destination: GuidedTourDestination.statistics,
      icon: ReleaseHighlightIcon.statistics,
      title: 'See your breakdown at a glance',
      description: 'Interactive donut charts compare assets and liabilities and break down every category. Tap any slice or row to see its exact share.',
    ),
    GuidedTourStep(
      target: GuidedTourTarget.portfolios,
      destination: GuidedTourDestination.portfolios,
      icon: ReleaseHighlightIcon.portfolio,
      title: 'Separate portfolios for every goal',
      description: 'Create separate portfolios — such as Personal, Family or Business — choose your Default portfolio, or switch anytime from the top bar.',
    ),
    GuidedTourStep(
      target: GuidedTourTarget.privacyAndSettings,
      destination: GuidedTourDestination.home,
      icon: ReleaseHighlightIcon.security,
      title: 'One-tap privacy, backups & refresher',
      description: 'Tap the eye icon to Hide balances in public. Open Settings for currency, 21 languages, App lock, encrypted backups, or to replay this tour.',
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
