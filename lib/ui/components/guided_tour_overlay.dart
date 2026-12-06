import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../domain/model/guided_tour.dart';
import '../../l10n/app_localizations.dart';
import '../theme/theme.dart';
import 'type_icons.dart';

/// Bundles the four Home-surface anchor keys so `HomeScreen` accepts one
/// optional object rather than four separate key parameters.
class HomeTourKeys {
  const HomeTourKeys({
    required this.netWorth,
    required this.addHolding,
    required this.categories,
    required this.appBarActions,
  });

  final GlobalKey netWorth;
  final GlobalKey addHolding;
  final GlobalKey categories;
  final GlobalKey appBarActions;
}

/// Holds the GlobalKey anchors for live surfaces highlighted by [GuidedTourOverlay].
class GuidedTourAnchors {
  GuidedTourAnchors()
    : home = HomeTourKeys(
        netWorth: GlobalKey(debugLabel: 'tour-net-worth'),
        addHolding: GlobalKey(debugLabel: 'tour-add-holding'),
        categories: GlobalKey(debugLabel: 'tour-categories'),
        appBarActions: GlobalKey(debugLabel: 'tour-privacy-settings'),
      );

  final HomeTourKeys home;
  final GlobalKey assetEditor = GlobalKey(debugLabel: 'tour-asset-editor');
  final GlobalKey liabilityEditor = GlobalKey(
    debugLabel: 'tour-liability-editor',
  );
  final GlobalKey statistics = GlobalKey(debugLabel: 'tour-statistics');
  final GlobalKey portfolios = GlobalKey(debugLabel: 'tour-portfolios');

  GlobalKey keyFor(GuidedTourTarget target) => switch (target) {
    GuidedTourTarget.netWorth => home.netWorth,
    GuidedTourTarget.addHolding => home.addHolding,
    GuidedTourTarget.assetEditor => assetEditor,
    GuidedTourTarget.liabilityEditor => liabilityEditor,
    GuidedTourTarget.categories => home.categories,
    GuidedTourTarget.statistics => statistics,
    GuidedTourTarget.portfolios => portfolios,
    GuidedTourTarget.privacyAndSettings => home.appBarActions,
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
    super.key,
  });

  final GuidedTourSession session;
  final GlobalKey anchorKey;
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
  late final AnimationController _entranceController;
  late final AnimationController _transitionController;
  bool _measurementScheduled = false;
  bool _pendingAnimateScroll = false;
  bool _settledCurrentGeneration = false;
  int _targetGeneration = 0;
  int _missingTargetRetries = 0;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _transitionController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
      value: 1,
    )..addStatusListener(_onTransitionStatus);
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

  @override
  void didUpdateWidget(GuidedTourOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.stepIndex != widget.session.stepIndex ||
        oldWidget.anchorKey != widget.anchorKey ||
        oldWidget.session.currentStep.target !=
            widget.session.currentStep.target) {
      _targetGeneration++;
      _settledCurrentGeneration = false;
      _scheduleMeasurement(animateScroll: true, resetRetries: true);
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
    super.dispose();
  }

  void _scheduleMeasurement({
    required bool animateScroll,
    required bool resetRetries,
  }) {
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
    if (animateScroll && initialTarget != null && initialTarget.mounted) {
      try {
        await Scrollable.ensureVisible(
          initialTarget,
          alignment: 0.12,
          duration: reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
        );
      } on Object {
        // Ignore if target is not inside a Scrollable.
      }
      if (!mounted || generation != _targetGeneration) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || generation != _targetGeneration) return;
    }

    final RenderObject? overlayObject = context.findRenderObject();
    if (overlayObject is! RenderBox || !overlayObject.hasSize) return;

    Rect? nextRect;
    final BuildContext? targetContext = widget.anchorKey.currentContext;
    final RenderObject? targetObject = targetContext?.findRenderObject();
    if (targetObject is RenderBox &&
        targetObject.hasSize &&
        targetObject.attached &&
        targetObject.size.width > 0 &&
        targetObject.size.height > 0) {
      final Offset topLeft = targetObject.localToGlobal(
        Offset.zero,
        ancestor: overlayObject,
      );
      final Size overlaySize = overlayObject.size;
      const double pad = 8;
      final double left = (topLeft.dx - pad).clamp(8.0, overlaySize.width - 16);
      final double top = (topLeft.dy - pad).clamp(4.0, overlaySize.height - 16);
      final double right = (topLeft.dx + targetObject.size.width + pad).clamp(
        left + 8,
        overlaySize.width - 8,
      );
      final double bottom = (topLeft.dy + targetObject.size.height + pad).clamp(
        top + 8,
        overlaySize.height - 4,
      );
      nextRect = Rect.fromLTRB(left, top, right, bottom);
    } else if (_missingTargetRetries < 2) {
      _missingTargetRetries++;
      _scheduleMeasurement(animateScroll: false, resetRetries: false);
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
    final double t = Curves.easeOutCubic.transform(_transitionController.value);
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

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final Size size = constraints.biggest;
        final Rect? cutout = _spotlightRect;
        final double safeTop = viewPadding.top + 12;
        final double safeBottom = (size.height - viewPadding.bottom - 12).clamp(
          safeTop + 80,
          size.height,
        );

        const double gap = 14;
        double? cardTop;
        double? cardBottom;
        double maxCardHeight = (safeBottom - safeTop).clamp(120.0, size.height);

        if (cutout != null) {
          final double safeSpan = (safeBottom - safeTop).clamp(
            120.0,
            size.height,
          );
          final double spaceAbove = cutout.top - gap - safeTop;
          final double spaceBelow = safeBottom - (cutout.bottom + gap);
          final double minComfortable = MediaQuery.textScalerOf(context)
              .scale(225)
              .clamp(185.0, safeSpan * 0.78);
          final bool placeBelow =
              spaceBelow >= minComfortable || spaceBelow >= spaceAbove;
          if (placeBelow && spaceBelow >= minComfortable) {
            cardTop = cutout.bottom + gap;
            maxCardHeight = spaceBelow;
          } else if (spaceAbove >= minComfortable) {
            cardBottom = size.height - (cutout.top - gap);
            maxCardHeight = spaceAbove;
          } else {
            if (spaceBelow >= spaceAbove) {
              cardBottom = viewPadding.bottom + 12;
            } else {
              cardTop = safeTop;
            }
            maxCardHeight = (safeSpan * 0.84).clamp(140.0, size.height);
          }
        }

        final Widget coachCard = GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: _onHorizontalDragStart,
          onHorizontalDragUpdate: _onHorizontalDragUpdate,
          onHorizontalDragEnd: (DragEndDetails details) =>
              _handleHorizontalSwipe(context, details),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 420,
              maxHeight: maxCardHeight.clamp(120.0, size.height),
            ),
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
        );

        return FadeTransition(
          opacity: CurvedAnimation(
            parent: _entranceController,
            curve: Curves.easeOutCubic,
          ),
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {},
                    onHorizontalDragStart: _onHorizontalDragStart,
                    onHorizontalDragUpdate: _onHorizontalDragUpdate,
                    onHorizontalDragEnd: (DragEndDetails details) =>
                        _handleHorizontalSwipe(context, details),
                    child: AnimatedBuilder(
                      animation: _transitionController,
                      builder: (BuildContext context, _) {
                        final double pulse = Curves.easeOutBack
                            .transform(_transitionController.value)
                            .clamp(0.0, 1.25);
                        return CustomPaint(
                          painter: _SpotlightPainter(
                            cutout: _interpolatedCutout(),
                            scrimColor: Colors.black.withValues(
                              alpha: isDark ? 0.74 : 0.60,
                            ),
                            ringColor: colors.primary,
                            haloExpansion: 2 + (1.25 - pulse).abs() * 4,
                            cardTop: cardTop,
                            cardBottom: cardBottom,
                          ),
                        );
                      },
                    ),
                  ),
                ),
                if (cardTop != null || cardBottom != null)
                  Positioned(
                    left: 16,
                    right: 16,
                    top: cardTop,
                    bottom: cardBottom,
                    child: Align(
                      alignment: cardTop != null
                          ? Alignment.topCenter
                          : Alignment.bottomCenter,
                      child: coachCard,
                    ),
                  )
                else
                  Center(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        safeTop,
                        16,
                        viewPadding.bottom + 12,
                      ),
                      child: coachCard,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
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

    return Material(
      key: const ValueKey<String>('guided-tour-card'),
      color: colors.surface,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(shapeLarge),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints cardConstraints) {
          final double progressFraction = (stepIndex + 1) / totalSteps;
          final Widget progressBar = TweenAnimationBuilder<double>(
            tween: Tween<double>(end: progressFraction),
            duration: reducedMotion
                ? Duration.zero
                : const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            builder: (BuildContext context, double value, _) =>
                LinearProgressIndicator(
                  value: value,
                  minHeight: 3,
                  backgroundColor: colors.surfaceContainerHighest,
                  valueColor: AlwaysStoppedAnimation<Color>(colors.primary),
                ),
          );

          final Widget header = Row(
            children: <Widget>[
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            releaseHighlightIcon(step.icon),
                            size: 13,
                            color: colors.onPrimaryContainer,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              stepCounter,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.onPrimaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(
                          color: colors.outlineVariant,
                          width: 0.8,
                        ),
                      ),
                      child: Text(
                        'Sample preview'.tr(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontSize: 10.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                key: const ValueKey<String>('guided-tour-exit'),
                visualDensity: VisualDensity.compact,
                tooltip: 'Exit tour'.tr(context),
                onPressed: onExit,
                icon: Icon(
                  Icons.close,
                  size: 20,
                  color: colors.onSurfaceVariant,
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
                Semantics(
                  header: true,
                  child: Text(
                    step.title.tr(context),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colors.onSurface,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  step.description.tr(context),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          );

          final Widget footer = Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (int i = 0; i < totalSteps; i++)
                      Semantics(
                        button: true,
                        selected: i == stepIndex,
                        label: 'Step {number}'
                            .tr(context)
                            .replaceAll('{number}', '${i + 1}'),
                        child: InkResponse(
                          key: ValueKey<String>('guided-tour-step-dot-$i'),
                          onTap: () {
                            unawaited(HapticFeedback.selectionClick());
                            onSelectStep(i);
                          },
                          radius: 12,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 2.5,
                              vertical: 6,
                            ),
                            child: AnimatedContainer(
                              duration: reducedMotion
                                  ? Duration.zero
                                  : const Duration(milliseconds: 180),
                              width: i == stepIndex ? 16 : 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: i == stepIndex
                                    ? colors.primary
                                    : colors.outlineVariant,
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    if (!isFirst)
                      TextButton(
                        onPressed: () {
                          unawaited(HapticFeedback.selectionClick());
                          onPrevious();
                        },
                        child: Text('Back'.tr(context)),
                      ),
                    FilledButton(
                      key: const ValueKey<String>('guided-tour-primary'),
                      onPressed: () {
                        unawaited(
                          isLast
                              ? HapticFeedback.lightImpact()
                              : HapticFeedback.selectionClick(),
                        );
                        onNext();
                      },
                      child: Text((isLast ? 'Done' : 'Next').tr(context)),
                    ),
                  ],
                ),
              ],
            ),
          );

          const EdgeInsetsDirectional cardPadding =
              EdgeInsetsDirectional.fromSTEB(18, 10, 10, 14);
          final double minPinnedChrome = MediaQuery.textScalerOf(context)
              .scale(215);
          if (cardConstraints.maxHeight < minPinnedChrome) {
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  progressBar,
                  Padding(
                    padding: cardPadding,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        header,
                        Padding(
                          padding: const EdgeInsetsDirectional.only(
                            end: 8,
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
              progressBar,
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
                            end: 8,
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
    );
  }
}

class _SpotlightPainter extends CustomPainter {
  const _SpotlightPainter({
    required this.cutout,
    required this.scrimColor,
    required this.ringColor,
    required this.haloExpansion,
    this.cardTop,
    this.cardBottom,
  });

  final Rect? cutout;
  final Color scrimColor;
  final Color ringColor;
  final double haloExpansion;
  final double? cardTop;
  final double? cardBottom;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect bounds = Offset.zero & size;
    final Paint scrimPaint = Paint()..color = scrimColor;
    final Rect? rect = cutout;
    if (rect == null) {
      canvas.drawRect(bounds, scrimPaint);
      return;
    }

    final RRect hole = RRect.fromRectAndRadius(rect, const Radius.circular(18));
    final Path scrimPath = Path.combine(
      PathOperation.difference,
      Path()..addRect(bounds),
      Path()..addRRect(hole),
    );
    canvas.drawPath(scrimPath, scrimPaint);

    final Paint glowPaint = Paint()
      ..color = ringColor.withValues(alpha: 0.24)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6;
    canvas.drawRRect(hole.inflate(haloExpansion), glowPaint);

    final Paint ringPaint = Paint()
      ..color = ringColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawRRect(hole, ringPaint);

    // Directional pointer stem connecting the spotlight ring to the coach card.
    final double cardWidth = (size.width - 32).clamp(0.0, 420.0);
    final double cardLeft = (size.width - cardWidth) / 2;
    final double cardRight = cardLeft + cardWidth;
    final double overlapLeft = math.max(cardLeft + 24, rect.left + 14);
    final double overlapRight = math.min(cardRight - 24, rect.right - 14);
    final double targetX = overlapLeft <= overlapRight
        ? rect.center.dx.clamp(overlapLeft, overlapRight)
        : rect.center.dx.clamp(rect.left + 12, rect.right - 12);
    final double cardAnchorX = targetX.clamp(cardLeft + 24, cardRight - 24);

    Offset? ringAnchor;
    Offset? cardAnchor;
    if (cardTop != null && cardTop! > rect.bottom + 4) {
      ringAnchor = Offset(targetX, rect.bottom + 1);
      cardAnchor = Offset(cardAnchorX, cardTop!);
    } else if (cardBottom != null) {
      final double cardUpperEdge = size.height - cardBottom!;
      if (cardUpperEdge < rect.top - 4) {
        ringAnchor = Offset(targetX, rect.top - 1);
        cardAnchor = Offset(cardAnchorX, cardUpperEdge);
      }
    }

    if (ringAnchor != null && cardAnchor != null) {
      final Paint stemPaint = Paint()
        ..color = ringColor.withValues(alpha: 0.72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.75
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(ringAnchor, cardAnchor, stemPaint);

      final Paint dotPaint = Paint()
        ..color = ringColor
        ..style = PaintingStyle.fill;
      canvas.drawCircle(ringAnchor, 3.2, dotPaint);
    }
  }

  @override
  bool shouldRepaint(_SpotlightPainter oldDelegate) =>
      oldDelegate.cutout != cutout ||
      oldDelegate.scrimColor != scrimColor ||
      oldDelegate.ringColor != ringColor ||
      oldDelegate.haloExpansion != haloExpansion ||
      oldDelegate.cardTop != cardTop ||
      oldDelegate.cardBottom != cardBottom;
}
