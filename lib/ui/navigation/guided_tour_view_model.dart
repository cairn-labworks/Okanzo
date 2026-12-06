import 'package:flutter/foundation.dart';

import '../../domain/model/guided_tour.dart';

/// Lightweight ChangeNotifier driving the active Guided Tour session.
/// Keeps UI state in plain foundation-only Dart so it can be unit-tested
/// independently of widgets and emits zero notifications when idle.
class GuidedTourViewModel extends ChangeNotifier {
  GuidedTourSession _session = const GuidedTourSession.inactive();

  GuidedTourSession get session => _session;
  bool get isActive => _session.isActive;
  int get stepIndex => _session.stepIndex;
  List<GuidedTourStep> get steps => AppGuidedTour.steps;
  GuidedTourStep get currentStep => _session.currentStep;
  bool get isFirstStep => _session.isFirstStep;
  bool get isLastStep => _session.isLastStep;

  void start([int initialStep = 0]) {
    final GuidedTourSession nextSession = _session.start(initialStep);
    if (nextSession == _session) return;
    _session = nextSession;
    notifyListeners();
  }

  void next() {
    final GuidedTourSession nextSession = _session.next();
    if (nextSession == _session) return;
    _session = nextSession;
    notifyListeners();
  }

  void previous() {
    final GuidedTourSession nextSession = _session.previous();
    if (nextSession == _session) return;
    _session = nextSession;
    notifyListeners();
  }

  void goToStep(int index) {
    final GuidedTourSession nextSession = _session.goToStep(index);
    if (nextSession == _session) return;
    _session = nextSession;
    notifyListeners();
  }

  void stop() {
    final GuidedTourSession nextSession = _session.stop();
    if (nextSession == _session) return;
    _session = nextSession;
    notifyListeners();
  }
}
