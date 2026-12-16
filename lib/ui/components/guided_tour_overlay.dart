import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../domain/model/guided_tour.dart';
import '../../l10n/app_localizations.dart';
import '../theme/app_material.dart';
import '../theme/theme.dart';
import 'type_icons.dart';

/// Keeps the highlighted surfaces separate from the controls the tour taps.
class HomeTourKeys {
  const HomeTourKeys({
    required this.netWorth,
    required this.addHolding,
    required this.addHoldingToggle,
    required this.categories,
    required this.categoryToggle,
    required this.hideBalances,
  });

  final GlobalKey netWorth;
  final GlobalKey addHolding;
  final GlobalKey addHoldingToggle;
  final GlobalKey categories;
  final GlobalKey categoryToggle;
  final GlobalKey hideBalances;
}

/// Holds the GlobalKey anchors for live surfaces highlighted by [GuidedTourOverlay].
class GuidedTourAnchors {
  GuidedTourAnchors()
    : home = HomeTourKeys(
        netWorth: GlobalKey(debugLabel: 'tour-net-worth'),
        addHolding: GlobalKey(debugLabel: 'tour-add-holding'),
        addHoldingToggle: GlobalKey(debugLabel: 'tour-add-holding-toggle'),
        categories: GlobalKey(debugLabel: 'tour-categories'),
        categoryToggle: GlobalKey(debugLabel: 'tour-category-toggle'),
        hideBalances: GlobalKey(debugLabel: 'tour-hide-balances'),
      );

  final HomeTourKeys home;
  final GlobalKey assetEditor = GlobalKey(debugLabel: 'tour-asset-editor');
  final GlobalKey assetType = GlobalKey(debugLabel: 'tour-asset-type');
  final GlobalKey liabilityEditor = GlobalKey(
    debugLabel: 'tour-liability-editor',
  );
  final GlobalKey liabilityType = GlobalKey(debugLabel: 'tour-liability-type');
  final GlobalKey statistics = GlobalKey(debugLabel: 'tour-statistics');
  final GlobalKey statisticsPlot = GlobalKey(
    debugLabel: 'tour-statistics-plot',
  );
  final GlobalKey portfolios = GlobalKey(debugLabel: 'tour-portfolios');

  GlobalKey keyFor(GuidedTourTarget target) => switch (target) {
    GuidedTourTarget.netWorth => home.netWorth,
    GuidedTourTarget.addHolding => home.addHolding,
    GuidedTourTarget.assetEditor => assetEditor,
    GuidedTourTarget.liabilityEditor => liabilityEditor,
    GuidedTourTarget.categories => home.categories,
    GuidedTourTarget.statistics => statistics,
    GuidedTourTarget.portfolios => portfolios,
    GuidedTourTarget.privacyAndSettings => home.netWorth,
  };

  GlobalKey? tapKeyFor(GuidedTourTarget target) => switch (target) {
    GuidedTourTarget.addHolding => home.addHoldingToggle,
    GuidedTourTarget.assetEditor => assetType,
    GuidedTourTarget.liabilityEditor => liabilityType,
    GuidedTourTarget.categories => home.categoryToggle,
    GuidedTourTarget.statistics => statisticsPlot,
    GuidedTourTarget.privacyAndSettings => home.hideBalances,
    _ => null,
  };
}

/// Contextual spotlight and coach-card overlay mounted conditionally inside
/// `AppShell` only while a Guided Tour is active.
class GuidedTourOverlay extends StatefulWidget {
  const GuidedTourOverlay({
    required this.session,
    required this.anchorKey,
    required this.onNext,
    required this.onPrevious,
    required this.onSelectStep,
    required this.onExit,
    this.tapAnchorKey,
    this.onReady,
    this.trackTargetGeometry = false,
    super.key,
  });

  final GuidedTourSession session;
  final GlobalKey anchorKey;
  final GlobalKey? tapAnchorKey;
  final VoidCallback? onReady;
  final bool trackTargetGeometry;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final ValueChanged<int> onSelectStep;
  final VoidCallback onExit;

  @override
  State<GuidedTourOverlay> createState() => _GuidedTourOverlayState();
}

class _GuidedTourOverlayState extends State<GuidedTourOverlay>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  Rect? _fromRect;
  Rect? _spotlightRect;
  Rect? _tapRect;
  late final AnimationController _entranceController;
  late final Animation<double> _entranceOpacity;
  late final AnimationController _transitionController;
  late final AnimationController _geometryController;
  bool _measurementScheduled = false;
  bool _pendingAnimateScroll = false;
  bool _settledCurrentGeneration = false;
  bool _stepReady = false;
  int _targetGeneration = 0;
  int _missingTargetRetries = 0;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _entranceOpacity = _entranceController.drive(
      CurveTween(curve: Curves.easeOutCubic),
    );
    _transitionController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
      value: 1,
    )..addStatusListener(_onTransitionStatus);
    _geometryController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    )..addListener(_trackGeometry);
    WidgetsBinding.instance.addObserver(this);
    _targetGeneration++;
    _scheduleMeasurement(animateScroll: true, resetRetries: true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _entranceController.value = 1;
      } else {
        unawaited(_entranceController.forward());
      }
    });
  }

  void _onTransitionStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed &&
        mounted &&
        !_settledCurrentGeneration) {
      _settledCurrentGeneration = true;
      _scheduleMeasurement(animateScroll: false, resetRetries: false);
    }
  }

  void _trackGeometry() =>
      _scheduleMeasurement(animateScroll: false, resetRetries: false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _entranceController.value = 1;
      _transitionController.value = 1;
      _geometryController.stop();
    }
  }

  @override
  void didUpdateWidget(GuidedTourOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.stepIndex != widget.session.stepIndex ||
        oldWidget.anchorKey != widget.anchorKey ||
        oldWidget.tapAnchorKey != widget.tapAnchorKey ||
        oldWidget.session.currentStep.target !=
            widget.session.currentStep.target) {
      _geometryController.stop();
      _transitionController.stop();
      _targetGeneration++;
      _tapRect = null;
      _stepReady = false;
      _settledCurrentGeneration = false;
      _scheduleMeasurement(animateScroll: true, resetRetries: true);
    } else {
      _scheduleMeasurement(animateScroll: false, resetRetries: false);
      if (oldWidget.trackTargetGeometry != widget.trackTargetGeometry) {
        _geometryController.stop();
        if (widget.trackTargetGeometry &&
            _stepReady &&
            !MediaQuery.disableAnimationsOf(context)) {
          unawaited(_geometryController.forward(from: 0));
        }
      }
    }
  }

  @override
  void didChangeMetrics() {
    _scheduleMeasurement(animateScroll: false, resetRetries: false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _transitionController
      ..removeStatusListener(_onTransitionStatus)
      ..dispose();
    _entranceController.dispose();
    _geometryController.dispose();
    super.dispose();
  }

  void _scheduleMeasurement({
    required bool animateScroll,
    required bool resetRetries,
  }) {
    if (!animateScroll && !_settledCurrentGeneration) return;
    if (resetRetries) _missingTargetRetries = 0;
    _pendingAnimateScroll = _pendingAnimateScroll || animateScroll;
    if (_measurementScheduled) return;
    _measurementScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measurementScheduled = false;
      if (!mounted) return;
      final bool shouldAnimateScroll = _pendingAnimateScroll;
      _pendingAnimateScroll = false;
      unawaited(
        _measureTarget(
          generation: _targetGeneration,
          animateScroll: shouldAnimateScroll,
        ),
      );
    });
  }

  Future<void> _measureTarget({
    required int generation,
    required bool animateScroll,
  }) async {
    if (!mounted || generation != _targetGeneration) return;
    final bool reducedMotion = MediaQuery.disableAnimationsOf(context);
    final BuildContext? initialTarget = widget.anchorKey.currentContext;
    if ((animateScroll || _geometryController.isAnimating) &&
        initialTarget != null &&
        initialTarget.mounted) {
      for (final ScrollPositionAlignmentPolicy policy
          in <ScrollPositionAlignmentPolicy>[
            ScrollPositionAlignmentPolicy.keepVisibleAtStart,
            ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          ]) {
        await Scrollable.ensureVisible(
          initialTarget,
          alignmentPolicy: policy,
          duration: animateScroll && !reducedMotion
              ? const Duration(milliseconds: 200)
              : Duration.zero,
          curve: Curves.easeOutCubic,
        );
        if (!mounted || generation != _targetGeneration) return;
      }
      if (!mounted || generation != _targetGeneration) return;
      if (animateScroll) await WidgetsBinding.instance.endOfFrame;
      if (!mounted || generation != _targetGeneration) return;
    }

    final RenderObject? overlayObject = context.findRenderObject();
    if (overlayObject is! RenderBox || !overlayObject.hasSize) return;

    final Rect? nextRect = _rectFor(widget.anchorKey, overlayObject);
    final GlobalKey? tapKey = widget.tapAnchorKey;
    final Rect? nextTapRect = tapKey == null
        ? null
        : _rectFor(tapKey, overlayObject);
    if (nextRect == null && _missingTargetRetries < 2) {
      _missingTargetRetries++;
      _scheduleMeasurement(animateScroll: animateScroll, resetRetries: false);
    }
    if (!_rectsClose(_tapRect, nextTapRect)) {
      setState(() => _tapRect = nextTapRect);
    }

    if (!_rectsClose(_spotlightRect, nextRect)) {
      final Rect? currentInterpolated = _interpolatedCutout();
      setState(() {
        _fromRect = currentInterpolated ?? nextRect;
        _spotlightRect = nextRect;
      });
      if (reducedMotion || !animateScroll) {
        _settledCurrentGeneration = true;
        _transitionController.value = 1;
      } else {
        unawaited(_transitionController.forward(from: 0));
      }
    } else {
      _settledCurrentGeneration = true;
    }
    if (nextRect != null && _settledCurrentGeneration && !_stepReady) {
      setState(() => _stepReady = true);
      widget.onReady?.call();
    }
  }

  Rect? _rectFor(GlobalKey key, RenderBox overlay) {
    final RenderObject? target = key.currentContext?.findRenderObject();
    if (target is! RenderBox ||
        !target.hasSize ||
        !target.attached ||
        target.size.isEmpty) {
      return null;
    }
    final Rect bounds = MatrixUtils.transformRect(
      target.getTransformTo(overlay),
      Offset.zero & target.size,
    ).inflate(8);
    final double left = bounds.left.clamp(8.0, overlay.size.width - 16);
    final double top = bounds.top.clamp(4.0, overlay.size.height - 16);
    return Rect.fromLTRB(
      left,
      top,
      bounds.right.clamp(left + 8, overlay.size.width - 8),
      bounds.bottom.clamp(top + 8, overlay.size.height - 4),
    );
  }

  double _dragDistanceX = 0;

  void _onHorizontalDragStart(DragStartDetails _) {
    _dragDistanceX = 0;
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    _dragDistanceX += details.delta.dx;
  }

  void _handleHorizontalSwipe(BuildContext context, DragEndDetails details) {
    final double velocity = details.primaryVelocity ?? 0;
    final double distance = _dragDistanceX;
    _dragDistanceX = 0;
    final bool hasVelocity = velocity.abs() >= 180;
    final bool hasDistance = distance.abs() >= 48;
    if (!hasVelocity && !hasDistance) return;
    final double signal = hasVelocity ? velocity : distance;
    final bool isRtl = Directionality.of(context) == TextDirection.rtl;
    final bool swipeNext = isRtl ? signal > 0 : signal < 0;
    if (swipeNext) {
      if (widget.session.isLastStep) {
        unawaited(HapticFeedback.lightImpact());
      } else {
        unawaited(HapticFeedback.selectionClick());
      }
      widget.onNext();
    } else if (!widget.session.isFirstStep) {
      unawaited(HapticFeedback.selectionClick());
      widget.onPrevious();
    }
  }

  Rect? _interpolatedCutout() {
    final Rect? end = _spotlightRect;
    if (end == null) return null;
    final Rect? start = _fromRect;
    if (start == null) return end;
    final double t = Curves.easeInOutCubic.transform(
      _transitionController.value,
    );
    return Rect.lerp(start, end, t);
  }

  static bool _rectsClose(Rect? a, Rect? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return false;
    return (a.left - b.left).abs() < 0.5 &&
        (a.top - b.top).abs() < 0.5 &&
        (a.right - b.right).abs() < 0.5 &&
        (a.bottom - b.bottom).abs() < 0.5;
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool isDark = theme.brightness == Brightness.dark;
    final EdgeInsets viewPadding = MediaQuery.viewPaddingOf(context);
    final GuidedTourStep step = widget.session.currentStep;
    final int stepIndex = widget.session.stepIndex;
    final int totalSteps = widget.session.steps.length;

    return FadeTransition(
      opacity: _entranceOpacity,
      child: AnimatedBuilder(
        animation: _transitionController,
        builder: (BuildContext context, _) {
          final Rect? cutout = _interpolatedCutout();
          final Rect? secondaryCutout =
              step.target == GuidedTourTarget.privacyAndSettings
              ? _tapRect
              : null;
          final Rect? protectedArea = cutout != null && secondaryCutout != null
              ? cutout.expandToInclude(secondaryCutout)
              : cutout;
          final bool isRtl = Directionality.of(context) == TextDirection.rtl;
          final Offset? touch = _demoTouch(step.target, _tapRect ?? cutout);
          return Semantics(
            container: true,
            explicitChildNodes: true,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: widget.onNext,
                    onHorizontalDragStart: _onHorizontalDragStart,
                    onHorizontalDragUpdate: _onHorizontalDragUpdate,
                    onHorizontalDragEnd: (DragEndDetails details) =>
                        _handleHorizontalSwipe(context, details),
                    child: CustomPaint(
                      painter: _SpotlightPainter(
                        cutout: cutout,
                        secondaryCutout: secondaryCutout,
                        scrimColor: Colors.black.withValues(
                          alpha: isDark ? 0.62 : 0.50,
                        ),
                        ringColor: colors.primary,
                        radius: 18,
                      ),
                    ),
                  ),
                ),
                if (touch != null && _stepReady)
                  Positioned(
                    key: const ValueKey<String>('guided-tour-tap-preview'),
                    left: touch.dx - 28,
                    top: touch.dy - 28,
                    child: _TapPreview(
                      key: ValueKey<int>(stepIndex),
                      delay:
                          step.target == GuidedTourTarget.addHolding ||
                              step.target == GuidedTourTarget.categories ||
                              step.target == GuidedTourTarget.privacyAndSettings
                          ? const Duration(milliseconds: 600)
                          : Duration.zero,
                    ),
                  ),
                Positioned.fill(
                  key: const ValueKey<String>('guided-tour-tip-layout'),
                  child: CustomMultiChildLayout(
                    delegate: _TourTipLayout(
                      spot: protectedArea,
                      padding: viewPadding,
                      isRtl: isRtl,
                    ),
                    children: <Widget>[
                      if (cutout != null)
                        LayoutId(
                          id: _TourPart.pointer,
                          child: IgnorePointer(
                            child: ExcludeSemantics(
                              child: Transform.rotate(
                                angle: math.pi / 4,
                                child: DecoratedBox(
                                  key: const ValueKey<String>(
                                    'guided-tour-pointer',
                                  ),
                                  decoration: BoxDecoration(
                                    color: appDialogBackgroundColor(context),
                                    border: Border.all(
                                      color: colors.outlineVariant,
                                      width: 0.8,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      LayoutId(
                        id: _TourPart.tip,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          excludeFromSemantics: true,
                          onTap: () {},
                          onHorizontalDragStart: _onHorizontalDragStart,
                          onHorizontalDragUpdate: _onHorizontalDragUpdate,
                          onHorizontalDragEnd: (DragEndDetails details) =>
                              _handleHorizontalSwipe(context, details),
                          child: _CoachCard(
                            step: step,
                            stepIndex: stepIndex,
                            totalSteps: totalSteps,
                            onNext: widget.onNext,
                            onPrevious: widget.onPrevious,
                            onSelectStep: widget.onSelectStep,
                            onExit: widget.onExit,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  static Offset? _demoTouch(GuidedTourTarget target, Rect? rect) {
    if (rect == null) return null;
    return switch (target) {
      GuidedTourTarget.netWorth || GuidedTourTarget.portfolios => null,
      GuidedTourTarget.privacyAndSettings => rect.center,
      GuidedTourTarget.statistics => Offset(
        rect.left + rect.width * 0.46,
        rect.top + rect.height * 0.42,
      ),
      GuidedTourTarget.addHolding => rect.center,
      GuidedTourTarget.assetEditor ||
      GuidedTourTarget.liabilityEditor => rect.center,
      GuidedTourTarget.categories => rect.center,
    };
  }
}

enum _TourPart { tip, pointer }

class _TourTipLayout extends MultiChildLayoutDelegate {
  _TourTipLayout({
    required this.spot,
    required this.padding,
    required this.isRtl,
  });

  final Rect? spot;
  final EdgeInsets padding;
  final bool isRtl;

  @override
  void performLayout(Size size) {
    const double gap = 14;
    final Rect bounds = EdgeInsets.fromLTRB(
      padding.left + 16,
      padding.top + 12,
      padding.right + 16,
      padding.bottom + 12,
    ).deflateRect(Offset.zero & size);
    final Rect? target = spot;
    final double above = target == null
        ? 0
        : math.max(0.0, target.top - gap - bounds.top);
    final double below = target == null
        ? 0
        : math.max(0.0, bounds.bottom - target.bottom - gap);
    final double left = target == null
        ? 0
        : math.max(0.0, target.left - gap - bounds.left);
    final double right = target == null
        ? 0
        : math.max(0.0, bounds.right - target.right - gap);
    final double verticalSpace = math.max(above, below);
    final double sideSpace = math.max(left, right);
    final bool useSide = verticalSpace < 180 && sideSpace >= 260;
    final double width = math.min(
      math.max(0.0, bounds.width),
      useSide ? math.min(360.0, sideSpace) : 360.0,
    );
    final Size tipSize = layoutChild(
      _TourPart.tip,
      BoxConstraints(
        minWidth: width,
        maxWidth: width,
        maxHeight: math.max(
          0.0,
          !useSide && verticalSpace > 0 ? verticalSpace : bounds.height,
        ),
      ),
    );

    double x = bounds.center.dx - tipSize.width / 2;
    double y = bounds.center.dy - tipSize.height / 2;
    if (target != null) {
      x = target.center.dx - tipSize.width / 2;
      if (below >= tipSize.height) {
        y = target.bottom + gap;
      } else if (above >= tipSize.height) {
        y = target.top - gap - tipSize.height;
      } else if (left >= tipSize.width || right >= tipSize.width) {
        final bool placeRight =
            right >= tipSize.width &&
            (left < tipSize.width || right > left || (right == left && !isRtl));
        x = placeRight ? target.right + gap : target.left - gap - tipSize.width;
        y = target.center.dy - tipSize.height / 2;
      } else {
        y = below >= above ? bounds.bottom - tipSize.height : bounds.top;
      }
    }
    final Offset position = Offset(
      x.clamp(bounds.left, math.max(bounds.left, bounds.right - tipSize.width)),
      y.clamp(bounds.top, math.max(bounds.top, bounds.bottom - tipSize.height)),
    );
    positionChild(_TourPart.tip, position);

    if (!hasChild(_TourPart.pointer)) return;
    final Rect tip = position & tipSize;
    if (target == null || tip.overlaps(target)) {
      layoutChild(_TourPart.pointer, BoxConstraints.tight(Size.zero));
      positionChild(_TourPart.pointer, position);
      return;
    }
    layoutChild(_TourPart.pointer, BoxConstraints.tight(const Size(12, 12)));
    final double pointerX = target.center.dx.clamp(
      tip.left + 24,
      math.max(tip.left + 24, tip.right - 24),
    );
    final double pointerY = target.center.dy.clamp(
      tip.top + 24,
      math.max(tip.top + 24, tip.bottom - 24),
    );
    final Offset center;
    if (tip.top >= target.bottom) {
      center = Offset(pointerX, tip.top);
    } else if (tip.bottom <= target.top) {
      center = Offset(pointerX, tip.bottom);
    } else if (tip.left >= target.right) {
      center = Offset(tip.left, pointerY);
    } else {
      center = Offset(tip.right, pointerY);
    }
    positionChild(_TourPart.pointer, center - const Offset(6, 6));
  }

  @override
  bool shouldRelayout(_TourTipLayout oldDelegate) =>
      spot != oldDelegate.spot ||
      padding != oldDelegate.padding ||
      isRtl != oldDelegate.isRtl;
}

class _TapPreview extends StatelessWidget {
  const _TapPreview({this.delay = Duration.zero, super.key});

  final Duration delay;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return const SizedBox.shrink();
    }
    final ColorScheme colors = Theme.of(context).colorScheme;
    final int duration = 1200 + delay.inMilliseconds;
    return IgnorePointer(
      child: ExcludeSemantics(
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: 1),
          duration: Duration(milliseconds: duration),
          builder: (BuildContext context, double value, _) {
            final double progress =
                ((value * duration - delay.inMilliseconds) / 1200).clamp(
                  0.0,
                  1.0,
                );
            final double opacity = progress < 0.15
                ? progress / 0.15
                : progress > 0.8
                ? (1 - progress) / 0.2
                : 1;
            final double press = (1 - ((progress - 0.45) / 0.15).abs()).clamp(
              0.0,
              1.0,
            );
            final double ripple = ((progress - 0.6) / 0.25).clamp(0.0, 1.0);
            return Opacity(
              opacity: opacity.clamp(0.0, 1.0),
              child: Transform.translate(
                offset:
                    const Offset(12, 18) *
                    (1 - (progress / 0.35).clamp(0.0, 1.0)),
                child: SizedBox.square(
                  dimension: 56,
                  child: Stack(
                    alignment: Alignment.center,
                    children: <Widget>[
                      if (ripple > 0)
                        Container(
                          width: 40 + 16 * ripple,
                          height: 40 + 16 * ripple,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(
                                alpha: 0.7 * (1 - ripple),
                              ),
                              width: 2,
                            ),
                          ),
                        ),
                      Transform.scale(
                        scale: 1 - press * 0.12,
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: colors.primary.withValues(alpha: 0.88),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                          child: Icon(
                            Icons.touch_app_rounded,
                            color: colors.onPrimary,
                            size: 24,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _CoachCard extends StatelessWidget {
  const _CoachCard({
    required this.step,
    required this.stepIndex,
    required this.totalSteps,
    required this.onNext,
    required this.onPrevious,
    required this.onSelectStep,
    required this.onExit,
  });

  final GuidedTourStep step;
  final int stepIndex;
  final int totalSteps;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final ValueChanged<int> onSelectStep;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool reducedMotion = MediaQuery.disableAnimationsOf(context);
    final bool isFirst = stepIndex == 0;
    final bool isLast = stepIndex == totalSteps - 1;
    final String stepCounter = '{current} of {total}'
        .tr(context)
        .replaceAll('{current}', '${stepIndex + 1}')
        .replaceAll('{total}', '$totalSteps');

    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        key: const ValueKey<String>('guided-tour-card'),
        color: appDialogBackgroundColor(context),
        elevation: 8,
        shadowColor: Colors.black.withValues(alpha: 0.35),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(shapeLarge),
          side: BorderSide(color: colors.outlineVariant, width: 0.8),
        ),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints cardConstraints) {
            final Widget header = Row(
              children: <Widget>[
                PopupMenuButton<int>(
                  key: const ValueKey<String>('guided-tour-step-picker'),
                  tooltip: 'Guided tour'.tr(context),
                  padding: EdgeInsets.zero,
                  onSelected: (int index) {
                    unawaited(HapticFeedback.selectionClick());
                    onSelectStep(index);
                  },
                  itemBuilder: (BuildContext context) => <PopupMenuEntry<int>>[
                    for (int i = 0; i < totalSteps; i++)
                      PopupMenuItem<int>(
                        key: ValueKey<String>('guided-tour-step-dot-$i'),
                        value: i,
                        child: Text(
                          '${i + 1}. ${AppGuidedTour.steps[i].title.tr(context)}',
                        ),
                      ),
                  ],
                  child: SizedBox(
                    height: 48,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          stepCounter,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.keyboard_arrow_down,
                          size: 16,
                          color: colors.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                Flexible(
                  child: Text(
                    'Sample preview'.tr(context),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            );

            final Widget bodyCopy = AnimatedSwitcher(
              duration: reducedMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              layoutBuilder: (
                Widget? currentChild,
                List<Widget> previousChildren,
              ) => currentChild ?? const SizedBox.shrink(),
              transitionBuilder: (Widget child, Animation<double> animation) =>
                  FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.06),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
              child: Column(
                key: ValueKey<int>(stepIndex),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(
                        releaseHighlightIcon(step.icon),
                        size: 20,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            step.title.tr(context),
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: colors.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    step.description.tr(context),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  if (isFirst) ...<Widget>[
                    const SizedBox(height: 10),
                    Text(
                      'Tap the page or Next to continue.'.tr(context),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            );

            final String skipLabel = 'Skip'.tr(context);
            final String backLabel = 'Back'.tr(context);
            final String primaryLabel = (isLast ? 'Done' : 'Next').tr(context);
            final Widget footer = Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                Tooltip(
                  message: 'Exit tour'.tr(context),
                  child: TextButton(
                    key: const ValueKey<String>('guided-tour-exit'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      foregroundColor: colors.onSurfaceVariant,
                    ),
                    onPressed: onExit,
                    child: Text(skipLabel),
                  ),
                ),
                if (!isFirst)
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: () {
                      unawaited(HapticFeedback.selectionClick());
                      onPrevious();
                    },
                    child: Text(backLabel),
                  ),
                FilledButton(
                  key: const ValueKey<String>('guided-tour-primary'),
                  autofocus: true,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  onPressed: () {
                    unawaited(
                      isLast
                          ? HapticFeedback.lightImpact()
                          : HapticFeedback.selectionClick(),
                    );
                    onNext();
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Flexible(child: Text(primaryLabel)),
                      const SizedBox(width: 8),
                      Icon(
                        isLast ? Icons.check : Icons.arrow_forward,
                        size: 18,
                      ),
                    ],
                  ),
                ),
              ],
            );

            const EdgeInsetsDirectional cardPadding =
                EdgeInsetsDirectional.fromSTEB(16, 4, 16, 12);
            final double actionWidth = cardConstraints.maxWidth - 32;
            final double padScale = MediaQuery.textScalerOf(context)
                .scale(1)
                .clamp(1.0, 2.0);
            Size buttonSize(String label, TextStyle? style, double extraWidth) {
              final double scaledExtra = extraWidth * padScale;
              final TextPainter painter = TextPainter(
                text: TextSpan(text: label, style: style),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
              )..layout(maxWidth: math.max(0, actionWidth - scaledExtra));
              final Size size = Size(
                math.max(48, painter.width + scaledExtra),
                math.max(48, painter.height + 28),
              );
              painter.dispose();
              return size;
            }

            final TextStyle? secondaryStyle =
                theme.textButtonTheme.style?.textStyle?.resolve(
                  <WidgetState>{},
                ) ??
                theme.textTheme.labelLarge;
            final TextStyle? primaryStyle =
                theme.filledButtonTheme.style?.textStyle?.resolve(
                  <WidgetState>{},
                ) ??
                theme.textTheme.labelLarge;
            double runWidth = 0;
            double runHeight = 0;
            double actionHeight = 0;
            for (final Size size in <Size>[
              buttonSize(skipLabel, secondaryStyle, 16),
              if (!isFirst) buttonSize(backLabel, secondaryStyle, 16),
              buttonSize(primaryLabel, primaryStyle, 54),
            ]) {
              if (runWidth > 0 && runWidth + 8 + size.width > actionWidth) {
                actionHeight += runHeight + 8;
                runWidth = 0;
                runHeight = 0;
              }
              runWidth += (runWidth > 0 ? 8 : 0) + size.width;
              runHeight = math.max(runHeight, size.height);
            }
            actionHeight += runHeight;
            final double minPinnedChrome = 120 + actionHeight;
            if (cardConstraints.maxHeight < minPinnedChrome) {
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Padding(
                      padding: cardPadding,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          header,
                          Padding(
                            padding: const EdgeInsetsDirectional.only(
                              bottom: 12,
                            ),
                            child: bodyCopy,
                          ),
                          footer,
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Flexible(
                  child: Padding(
                    padding: cardPadding,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        header,
                        Flexible(
                          child: SingleChildScrollView(
                            padding: const EdgeInsetsDirectional.only(
                              bottom: 12,
                            ),
                            child: bodyCopy,
                          ),
                        ),
                        footer,
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SpotlightPainter extends CustomPainter {
  const _SpotlightPainter({
    required this.cutout,
    required this.scrimColor,
    required this.ringColor,
    required this.radius,
    this.secondaryCutout,
  });

  final Rect? cutout;
  final Rect? secondaryCutout;
  final Color scrimColor;
  final Color ringColor;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect bounds = Offset.zero & size;
    final Paint scrimPaint = Paint()..color = scrimColor;
    final Rect? rect = cutout;
    if (rect == null) {
      canvas.drawRect(bounds, scrimPaint);
      return;
    }

    final RRect hole = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    Path holes = Path()..addRRect(hole);
    final Rect? secondary = secondaryCutout;
    final RRect? secondaryHole = secondary == null
        ? null
        : RRect.fromRectAndRadius(secondary, const Radius.circular(28));
    if (secondaryHole != null) {
      holes = Path.combine(
        PathOperation.union,
        holes,
        Path()..addRRect(secondaryHole),
      );
    }
    final Path scrimPath = Path.combine(
      PathOperation.difference,
      Path()..addRect(bounds),
      holes,
    );
    canvas.drawPath(scrimPath, scrimPaint);

    final Paint ringPaint = Paint()
      ..color = ringColor.withValues(alpha: 0.65)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25;
    canvas.drawRRect(hole, ringPaint);
    if (secondaryHole != null) canvas.drawRRect(secondaryHole, ringPaint);
  }

  @override
  bool shouldRepaint(_SpotlightPainter oldDelegate) =>
      oldDelegate.cutout != cutout ||
      oldDelegate.secondaryCutout != secondaryCutout ||
      oldDelegate.scrimColor != scrimColor ||
      oldDelegate.ringColor != ringColor ||
      oldDelegate.radius != radius;
}
