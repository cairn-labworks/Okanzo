import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/motion.dart';

/// One wedge of a [DonutChart].
@immutable
class PieSlice {
  const PieSlice(this.label, this.value, this.color);

  final String label;
  final double value;
  final Color color;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PieSlice &&
          other.label == label &&
          other.value == value &&
          other.color == color;

  @override
  int get hashCode => Object.hash(label, value, color);
}

/// A dependency-free donut chart with an initial arc sweep and smooth wedge
/// focus motion. Tapping a wedge reports its index through [onSelect] (tapping
/// the selected wedge again, or the empty hole, clears the selection by
/// reporting null). The [child] is rendered in the donut hole.
class DonutChart extends StatefulWidget {
  const DonutChart({
    required this.slices,
    required this.selectedIndex,
    required this.onSelect,
    required this.child,
    this.diameter = 220,
    this.thicknessRatio = 0.42,
    this.holePadding = 8,
    super.key,
  });

  final List<PieSlice> slices;
  final int? selectedIndex;
  final ValueChanged<int?> onSelect;
  final Widget child;
  final double diameter;
  final double thicknessRatio;

  /// Radial clearance kept between the inner edge of the ring and [child].
  final double holePadding;

  static const double _gapDegrees = 1.5;
  static const double _maxLift = 3.5;

  /// Radius of the unpainted inner hole before [holePadding] is subtracted.
  double get innerRadius => (diameter / 2) * (1 - thicknessRatio);

  @override
  State<DonutChart> createState() => _DonutChartState();
}

class _DonutChartState extends State<DonutChart> with TickerProviderStateMixin {
  late final AnimationController _entryController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );
  late final Animation<double> _entryProgress = _entryController.drive(
    CurveTween(curve: emphasizedDecelerate),
  );
  late final AnimationController _selectionController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    value: 1,
  );
  late final Animation<double> _selectionProgress = _selectionController.drive(
    CurveTween(curve: emphasizedDecelerate),
  );
  late final Listenable _repaintAnimation = Listenable.merge(<Listenable>[
    _entryProgress,
    _selectionProgress,
  ]);
  int? _previousSelectedIndex;
  bool _entryStarted = false;

  double get _total =>
      widget.slices.fold<double>(0, (double sum, PieSlice s) => sum + s.value);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _entryController.value = 1;
      _selectionController.value = 1;
      _entryStarted = true;
    } else if (!_entryStarted) {
      _entryStarted = true;
      _entryController.forward();
    }
  }

  @override
  void didUpdateWidget(DonutChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (MediaQuery.disableAnimationsOf(context)) {
      _entryController.value = 1;
      _selectionController.value = 1;
      _previousSelectedIndex = widget.selectedIndex;
      return;
    }
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      _previousSelectedIndex = oldWidget.selectedIndex;
      _selectionController.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _entryController.dispose();
    _selectionController.dispose();
    super.dispose();
  }

  void _handleTap(Offset local) {
    final double total = _total;
    if (total <= 0) return;
    final Offset center = Offset(widget.diameter / 2, widget.diameter / 2);
    final double dx = local.dx - center.dx;
    final double dy = local.dy - center.dy;
    final double distance = math.sqrt(dx * dx + dy * dy);
    final double baseOuter = widget.diameter / 2;
    final double inner = widget.innerRadius;
    if (distance < inner || distance > baseOuter + DonutChart._maxLift) {
      widget.onSelect(null);
      return;
    }
    // Angle clockwise from 12 o'clock, matching the arc drawing.
    double theta = math.atan2(dy, dx) * 180 / math.pi;
    theta = (theta + 90 + 360) % 360;
    double accumulated = 0;
    for (int i = 0; i < widget.slices.length; i++) {
      final double sweep = widget.slices[i].value / total * 360;
      if (theta >= accumulated && theta < accumulated + sweep) {
        final double sliceOuter =
            baseOuter + (widget.selectedIndex == i ? DonutChart._maxLift : 0);
        if (distance > sliceOuter) {
          widget.onSelect(null);
          return;
        }
        widget.onSelect(widget.selectedIndex == i ? null : i);
        return;
      }
      accumulated += sweep;
    }
  }

  @override
  Widget build(BuildContext context) {
    final double safeHoleRadius = math.max(
      0,
      widget.innerRadius - widget.holePadding,
    );
    return SizedBox(
      width: widget.diameter,
      height: widget.diameter,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (TapDownDetails details) =>
            _handleTap(details.localPosition),
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _repaintAnimation,
            builder: (BuildContext context, Widget? child) => CustomPaint(
              painter: _DonutPainter(
                slices: widget.slices,
                selectedIndex: widget.selectedIndex,
                previousSelectedIndex: _previousSelectedIndex,
                selectionT: _selectionProgress.value,
                sweepProgress: _entryProgress.value,
                thicknessRatio: widget.thicknessRatio,
                gapDegrees: DonutChart._gapDegrees,
              ),
              child: child,
            ),
            child: _DonutHoleSlot(
              holeRadius: safeHoleRadius,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Centers [child] inside the circular donut hole of [holeRadius], scaling it
/// down uniformly only when its bounding-box diagonal would cross [holeRadius].
class _DonutHoleSlot extends SingleChildRenderObjectWidget {
  const _DonutHoleSlot({required this.holeRadius, required super.child});

  final double holeRadius;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderDonutHoleSlot(holeRadius: holeRadius);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderDonutHoleSlot renderObject,
  ) {
    renderObject.holeRadius = holeRadius;
  }
}

class _RenderDonutHoleSlot extends RenderBox
    with RenderObjectWithChildMixin<RenderBox> {
  _RenderDonutHoleSlot({required double holeRadius}) : _holeRadius = holeRadius;

  static const double _preferredWidthFactor = 1.85;

  double _holeRadius;
  double _scale = 1;
  final LayerHandle<TransformLayer> _transformLayer =
      LayerHandle<TransformLayer>();

  double get holeRadius => _holeRadius;

  set holeRadius(double value) {
    if (_holeRadius == value) return;
    _holeRadius = value;
    markNeedsLayout();
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    size = constraints.biggest;
    final RenderBox? currentChild = child;
    if (currentChild == null) {
      _scale = 1;
      return;
    }
    final double maxWidth = math.max(0, _holeRadius * _preferredWidthFactor);
    currentChild.layout(
      BoxConstraints(maxWidth: maxWidth),
      parentUsesSize: true,
    );
    final Size childSize = currentChild.size;
    final double halfDiagonal =
        math.sqrt(
          childSize.width * childSize.width +
              childSize.height * childSize.height,
        ) /
        2;
    _scale = (halfDiagonal > 0 && halfDiagonal > _holeRadius)
        ? (_holeRadius / halfDiagonal)
        : 1;
  }

  Matrix4 _buildTransform() {
    final Size childSize = child!.size;
    final double dx = (size.width - childSize.width * _scale) / 2;
    final double dy = (size.height - childSize.height * _scale) / 2;
    return Matrix4.translationValues(dx, dy, 0)
      ..multiply(Matrix4.diagonal3Values(_scale, _scale, 1));
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.multiply(_buildTransform());
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final RenderBox? currentChild = child;
    if (currentChild == null || _holeRadius <= 0) {
      _transformLayer.layer = null;
      return;
    }
    if (_scale == 1) {
      _transformLayer.layer = null;
      final Offset childOffset = Offset(
        (size.width - currentChild.size.width) / 2,
        (size.height - currentChild.size.height) / 2,
      );
      context.paintChild(currentChild, offset + childOffset);
      return;
    }
    _transformLayer.layer = context.pushTransform(
      needsCompositing,
      offset,
      _buildTransform(),
      (PaintingContext innerContext, Offset innerOffset) {
        innerContext.paintChild(currentChild, innerOffset);
      },
      oldLayer: _transformLayer.layer,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final RenderBox? currentChild = child;
    if (currentChild == null || _holeRadius <= 0) return false;
    return result.addWithPaintTransform(
      transform: _buildTransform(),
      position: position,
      hitTest: (BoxHitTestResult res, Offset transformed) =>
          currentChild.hitTest(res, position: transformed),
    );
  }

  @override
  void dispose() {
    _transformLayer.layer = null;
    super.dispose();
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter({
    required this.slices,
    required this.selectedIndex,
    required this.previousSelectedIndex,
    required this.selectionT,
    required this.sweepProgress,
    required this.thicknessRatio,
    required this.gapDegrees,
  });

  final List<PieSlice> slices;
  final int? selectedIndex;
  final int? previousSelectedIndex;
  final double selectionT;
  final double sweepProgress;
  final double thicknessRatio;
  final double gapDegrees;

  static double _alphaFor(int index, int? active) =>
      active != null && active != index ? 0.30 : 1.0;

  static double _liftFor(int index, int? active) =>
      active == index ? DonutChart._maxLift : 0.0;

  @override
  void paint(Canvas canvas, Size size) {
    final double total = slices.fold<double>(
      0,
      (double sum, PieSlice s) => sum + s.value,
    );
    if (total <= 0 || sweepProgress <= 0) return;

    final double outer = math.min(size.width, size.height) / 2;
    final double baseStroke = outer * thicknessRatio;
    final double baseRadius = outer - baseStroke / 2;
    final Offset center = Offset(size.width / 2, size.height / 2);

    double startAngle = -90;
    for (int index = 0; index < slices.length; index++) {
      final PieSlice slice = slices[index];
      final double fullSweep = slice.value / total * 360;
      final double animatedSweep = fullSweep * sweepProgress;
      final double visibleSweep = math.max(0, animatedSweep - gapDegrees);
      if (visibleSweep > 0) {
        final double alpha = lerpDouble(
          _alphaFor(index, previousSelectedIndex),
          _alphaFor(index, selectedIndex),
          selectionT,
        )!;
        final double lift = lerpDouble(
          _liftFor(index, previousSelectedIndex),
          _liftFor(index, selectedIndex),
          selectionT,
        )!;
        final double stroke = baseStroke + lift;
        final Rect rect = Rect.fromCircle(
          center: center,
          radius: baseRadius + lift / 2,
        );
        final Paint paint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = slice.color.withValues(alpha: alpha);
        canvas.drawArc(
          rect,
          startAngle * math.pi / 180,
          visibleSweep * math.pi / 180,
          false,
          paint,
        );
      }
      startAngle += fullSweep * sweepProgress;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter oldDelegate) =>
      oldDelegate.selectedIndex != selectedIndex ||
      oldDelegate.previousSelectedIndex != previousSelectedIndex ||
      oldDelegate.selectionT != selectionT ||
      oldDelegate.sweepProgress != sweepProgress ||
      oldDelegate.thicknessRatio != thicknessRatio ||
      oldDelegate.gapDegrees != gapDegrees ||
      !listEquals(oldDelegate.slices, slices);
}
