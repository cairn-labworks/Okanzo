import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

const Curve interactionCurve = Curves.easeOutCubic;
const Curve emphasizedDecelerate = Cubic(0.16, 1, 0.3, 1);
const Curve exitAccelerate = Curves.easeInCubic;
const Duration _interactionDuration = Duration(milliseconds: 180);

Duration interactionDuration(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : _interactionDuration;

Duration motionDuration(BuildContext context, Duration normal) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : normal;

class AppPageTransitionsBuilder extends PredictiveBackPageTransitionsBuilder {
  const AppPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 180);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return MediaQuery.disableAnimationsOf(context)
        ? child
        : super.buildTransitions(
            route,
            context,
            animation,
            secondaryAnimation,
            child,
          );
  }
}

/// Animates the replacement in place without retaining the outgoing content.
class MotionEntrance extends StatefulWidget {
  const MotionEntrance({
    required this.trigger,
    required this.child,
    this.distance = 6,
    this.enabled = true,
    super.key,
  });

  final Object trigger;
  final Widget child;
  final double distance;
  final bool enabled;

  @override
  State<MotionEntrance> createState() => _MotionEntranceState();
}

class _MotionEntranceState extends State<MotionEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _interactionDuration,
    value: 1,
  );
  late final Animation<double> _progress = _controller.drive(
    CurveTween(curve: emphasizedDecelerate),
  );
  late final Animation<double> _opacity = _progress.drive(
    Tween<double>(begin: 0.72, end: 1),
  );

  bool get _enabled =>
      widget.enabled && !MediaQuery.disableAnimationsOf(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_enabled) _controller.value = 1;
  }

  @override
  void didUpdateWidget(MotionEntrance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_enabled) {
      _controller.value = 1;
    } else if (oldWidget.trigger != widget.trigger) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: widget.distance == 0
          ? widget.child
          : AnimatedBuilder(
              animation: _progress,
              builder: (BuildContext context, Widget? child) =>
                  Transform.translate(
                    offset: Offset(0, widget.distance * (1 - _progress.value)),
                    child: child,
                  ),
              child: widget.child,
            ),
    );
  }
}

/// Shared horizontal-axis transition that slides incoming content along the
/// reading direction based on whether [index] increased or decreased.
class DirectionalAxisTransition extends StatefulWidget {
  const DirectionalAxisTransition({
    required this.index,
    required this.child,
    this.distance = 14,
    this.verticalDistance = 6,
    this.duration = const Duration(milliseconds: 220),
    this.enabled = true,
    super.key,
  });

  final int index;
  final Widget child;
  final double distance;
  final double verticalDistance;
  final Duration duration;
  final bool enabled;

  @override
  State<DirectionalAxisTransition> createState() =>
      _DirectionalAxisTransitionState();
}

class _DirectionalAxisTransitionState extends State<DirectionalAxisTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: 1,
  );
  late final Animation<double> _progress = _controller.drive(
    CurveTween(curve: emphasizedDecelerate),
  );
  late final Animation<double> _opacity = _progress.drive(
    Tween<double>(begin: 0.58, end: 1),
  );
  int _direction = 1;

  bool get _enabled =>
      widget.enabled && !MediaQuery.disableAnimationsOf(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_enabled) _controller.value = 1;
  }

  @override
  void didUpdateWidget(DirectionalAxisTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      _controller.duration = widget.duration;
    }
    if (!_enabled) {
      _controller.value = 1;
    } else if (oldWidget.index != widget.index) {
      _direction = widget.index > oldWidget.index ? 1 : -1;
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double rtlSign = Directionality.of(context) == TextDirection.rtl
        ? -1
        : 1;
    return FadeTransition(
      opacity: _opacity,
      child: AnimatedBuilder(
        animation: _progress,
        builder: (BuildContext context, Widget? child) {
          final double remaining = 1 - _progress.value;
          final double dx = widget.distance * _direction * rtlSign * remaining;
          final double dy = widget.verticalDistance * remaining;
          return Transform.translate(offset: Offset(dx, dy), child: child);
        },
        child: widget.child,
      ),
    );
  }
}

/// Calm cross-settle for monetary figures on currency flips, portfolio
/// switches, live estimates, and un-masking reveals. Turning privacy masking
/// ON snaps immediately so balances are never left partially visible mid-fade.
class BalanceVeilSwitch extends StatefulWidget {
  const BalanceVeilSwitch({
    required this.valueKey,
    required this.masked,
    required this.child,
    this.alignment = AlignmentDirectional.centerStart,
    this.travel = 6,
    super.key,
  });

  final Object valueKey;
  final bool masked;
  final Widget child;
  final AlignmentGeometry alignment;
  final double travel;

  @override
  State<BalanceVeilSwitch> createState() => _BalanceVeilSwitchState();
}

class _BalanceVeilSwitchState extends State<BalanceVeilSwitch>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: 1,
  );
  late final Animation<double> _progress = _controller.drive(
    CurveTween(curve: emphasizedDecelerate),
  );
  late final Animation<double> _opacity = _progress.drive(
    Tween<double>(begin: 0.35, end: 1),
  );
  bool _revealTransition = false;

  bool get _reduced => MediaQuery.disableAnimationsOf(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduced || widget.masked) _controller.value = 1;
  }

  @override
  void didUpdateWidget(BalanceVeilSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Turning privacy masking on must conceal balances immediately.
    if (_reduced || widget.masked) {
      _controller.stop();
      _controller.value = 1;
      _revealTransition = false;
      return;
    }
    if (oldWidget.masked && !widget.masked) {
      _revealTransition = true;
      _controller.duration = const Duration(milliseconds: 220);
      _controller.forward(from: 0);
    } else if (oldWidget.valueKey != widget.valueKey) {
      _revealTransition = false;
      _controller.duration = const Duration(milliseconds: 220);
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_reduced) return widget.child;
    return FadeTransition(
      opacity: _opacity,
      child: AnimatedBuilder(
        animation: _progress,
        builder: (BuildContext context, Widget? child) {
          final double t = _progress.value;
          if (_revealTransition) {
            final double scale = 0.97 + 0.03 * t;
            return Transform.scale(
              scale: scale,
              alignment: widget.alignment,
              child: child,
            );
          }
          final double dy = widget.travel * (1 - t);
          return Transform.translate(offset: Offset(0, dy), child: child);
        },
        child: widget.child,
      ),
    );
  }
}

/// Runs a single capped entrance stagger when a list item mounts inside an
/// expanded category group, with zero idle tickers once settled.
class MotionStaggerItem extends StatefulWidget {
  const MotionStaggerItem({
    required this.index,
    required this.child,
    this.maxStaggerIndex = 5,
    this.stepMs = 24,
    this.distance = 8,
    super.key,
  });

  final int index;
  final Widget child;
  final int maxStaggerIndex;
  final int stepMs;
  final double distance;

  @override
  State<MotionStaggerItem> createState() => _MotionStaggerItemState();
}

class _MotionStaggerItemState extends State<MotionStaggerItem>
    with SingleTickerProviderStateMixin {
  late final int _clampedIndex = widget.index.clamp(0, widget.maxStaggerIndex);
  late final int _delayMs = _clampedIndex * widget.stepMs;
  late final int _totalMs = _delayMs + 190;
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _totalMs),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
      _started = true;
    } else if (!_started) {
      _started = true;
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    final double startFraction = _totalMs > 0 ? _delayMs / _totalMs : 0;
    final Animation<double> curved = CurvedAnimation(
      parent: _controller,
      curve: Interval(startFraction, 1, curve: emphasizedDecelerate),
    );
    return AnimatedBuilder(
      animation: curved,
      builder: (BuildContext context, Widget? child) {
        final double t = curved.value;
        return Opacity(
          opacity: (0.2 + 0.8 * t).clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, widget.distance * (1 - t)),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// Smoothly rotates an expand chevron 180 degrees as disclosure toggles.
class AnimatedChevron extends StatelessWidget {
  const AnimatedChevron({
    required this.expanded,
    required this.color,
    this.size = 18,
    this.semanticLabel,
    super.key,
  });

  final bool expanded;
  final Color color;
  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return AnimatedRotation(
      turns: expanded ? 0.5 : 0.0,
      duration: motionDuration(context, const Duration(milliseconds: 200)),
      curve: emphasizedDecelerate,
      child: Icon(
        Icons.expand_more,
        size: size,
        color: color,
        semanticLabel: semanticLabel,
      ),
    );
  }
}

/// Draws a calm checkmark stroke inside a tonal ring once on mount, used for
/// holding save confirmation without celebration gimmicks.
class AnimatedCheckBadge extends StatefulWidget {
  const AnimatedCheckBadge({
    required this.color,
    required this.backgroundColor,
    this.size = 24,
    super.key,
  });

  final Color color;
  final Color backgroundColor;
  final double size;

  @override
  State<AnimatedCheckBadge> createState() => _AnimatedCheckBadgeState();
}

class _AnimatedCheckBadgeState extends State<AnimatedCheckBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
  );
  late final Animation<double> _progress = _controller.drive(
    CurveTween(curve: emphasizedDecelerate),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
      _started = true;
    } else if (!_started) {
      _started = true;
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: widget.size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: widget.backgroundColor,
          shape: BoxShape.circle,
        ),
        child: AnimatedBuilder(
          animation: _progress,
          builder: (BuildContext context, _) => CustomPaint(
            painter: _CheckStrokePainter(
              progress: _progress.value,
              color: widget.color,
            ),
          ),
        ),
      ),
    );
  }
}

class _CheckStrokePainter extends CustomPainter {
  const _CheckStrokePainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final Path path = Path()
      ..moveTo(size.width * 0.27, size.height * 0.52)
      ..lineTo(size.width * 0.44, size.height * 0.68)
      ..lineTo(size.width * 0.74, size.height * 0.34);
    final Path drawn = Path();
    for (final PathMetric metric in path.computeMetrics()) {
      drawn.addPath(
        metric.extractPath(0, metric.length * progress.clamp(0.0, 1.0)),
        Offset.zero,
      );
    }
    canvas.drawPath(
      drawn,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * 0.11
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_CheckStrokePainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

/// Calm scale-and-fade entrance for dialogs and pickers (0.96 -> 1.0, 200ms)
/// matching the prototype's `.app-dialog[open]` curve. Zero idle tickers once
/// settled and skipped cleanly when animations are disabled.
class MotionDialogEntrance extends StatefulWidget {
  const MotionDialogEntrance({required this.child, super.key});

  final Widget child;

  @override
  State<MotionDialogEntrance> createState() => _MotionDialogEntranceState();
}

class _MotionDialogEntranceState extends State<MotionDialogEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  late final Animation<double> _progress = _controller.drive(
    CurveTween(curve: emphasizedDecelerate),
  );
  late final Animation<double> _opacity = _progress.drive(
    Tween<double>(begin: 0.4, end: 1),
  );
  late final Animation<double> _scale = _progress.drive(
    Tween<double>(begin: 0.96, end: 1),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
      _started = true;
    } else if (!_started) {
      _started = true;
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return FadeTransition(
      opacity: _opacity,
      child: ScaleTransition(scale: _scale, child: widget.child),
    );
  }
}

class DisclosureSize extends StatelessWidget {
  const DisclosureSize({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final Duration duration = interactionDuration(context);
    // A zero-duration AnimatedSize can notify its layout listener mid-layout.
    if (duration == Duration.zero) return child;
    return AnimatedSize(
      duration: duration,
      curve: emphasizedDecelerate,
      alignment: Alignment.topCenter,
      child: child,
    );
  }
}
