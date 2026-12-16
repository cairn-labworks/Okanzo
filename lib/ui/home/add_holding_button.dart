import 'dart:ui';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../theme/motion.dart';

class AddHoldingButton extends StatelessWidget {
  const AddHoldingButton({
    required this.onAsset,
    required this.onLiability,
    super.key,
  });

  final VoidCallback onAsset;
  final VoidCallback onLiability;

  Future<void> _open(BuildContext context) async {
    final RenderBox button = context.findRenderObject()! as RenderBox;
    final RenderBox overlay =
        Navigator.of(
              context,
              rootNavigator: true,
            ).overlay!.context.findRenderObject()!
            as RenderBox;
    final Rect anchor =
        button.localToGlobal(Offset.zero, ancestor: overlay) & button.size;
    final double endInset = Directionality.of(context) == TextDirection.ltr
        ? overlay.size.width - anchor.right
        : anchor.left;
    final double bottomInset = overlay.size.height - anchor.bottom;
    final bool reducedMotion = MediaQuery.disableAnimationsOf(context);
    final bool? asset = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close'.tr(context),
      barrierColor: Colors.transparent,
      transitionDuration: reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 360),
      pageBuilder: (context, animation, secondaryAnimation) =>
          const SizedBox.shrink(),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final double progress = animation.status == AnimationStatus.reverse
            ? exitAccelerate.transform(animation.value)
            : emphasizedDecelerate.transform(animation.value);
        final double endWidth = (MediaQuery.sizeOf(context).width - 32).clamp(
          0,
          272,
        );
        final double width = lerpDouble(anchor.width, endWidth, progress)!;
        return Stack(
          children: <Widget>[
            Positioned.fill(
              child: GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                behavior: HitTestBehavior.opaque,
                child: BackdropFilter(
                  filter: ImageFilter.blur(
                    sigmaX: 4 * progress,
                    sigmaY: 4 * progress,
                  ),
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: .08 * progress),
                  ),
                ),
              ),
            ),
            PositionedDirectional(
              end: endInset,
              bottom: bottomInset,
              width: width,
              child: AddHoldingSurface(
                surfaceKey: const ValueKey<String>('expanded-add-holding'),
                width: width,
                maxHeight:
                    (MediaQuery.sizeOf(context).height -
                            bottomInset -
                            MediaQuery.paddingOf(context).top)
                        .clamp(0, double.infinity),
                buttonHeight: anchor.height,
                progress: progress,
                choiceProgress: animation.value,
                onAsset: () => Navigator.of(context).pop(true),
                onLiability: () => Navigator.of(context).pop(false),
                onClose: () => Navigator.of(context).pop(),
              ),
            ),
          ],
        );
      },
    );
    if (!context.mounted || asset == null) return;
    if (asset) {
      onAsset();
    } else {
      onLiability();
    }
  }

  @override
  Widget build(BuildContext context) => Builder(
    builder: (BuildContext buttonContext) => FilledButton.icon(
      key: const ValueKey<String>('add-holding'),
      onPressed: () => _open(buttonContext),
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 54),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      icon: const Icon(Icons.add, size: 20),
      label: Text('Add holding'.tr(context)),
    ),
  );
}

/// The expanding surface shared by the live control and its read-only tour.
class AddHoldingSurface extends StatelessWidget {
  const AddHoldingSurface({
    required this.width,
    required this.buttonHeight,
    required this.progress,
    required this.choiceProgress,
    this.maxHeight,
    this.toggleKey,
    this.surfaceKey,
    this.onAsset,
    this.onLiability,
    this.onClose,
    super.key,
  });

  final double width;
  final double buttonHeight;
  final double progress;
  final double choiceProgress;
  final double? maxHeight;
  final Key? toggleKey;
  final Key? surfaceKey;
  final VoidCallback? onAsset;
  final VoidCallback? onLiability;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return Material(
      key: surfaceKey,
      color: colors.primary,
      textStyle: theme.textTheme.bodyMedium!.copyWith(color: colors.onPrimary),
      elevation: 3 + 5 * progress,
      borderRadius: BorderRadius.circular(16 + 6 * progress),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight ?? double.infinity),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (progress > 0) ...<Widget>[
                ClipRect(
                  child: Align(
                    heightFactor: progress,
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        children: <Widget>[
                          _Choice(
                            progress: choiceProgress,
                            start: .33,
                            icon: Icons.trending_up,
                            label: 'An asset'.tr(context),
                            subtitle: 'Something you own'.tr(context),
                            iconColor: const Color(0xFF27583B),
                            iconBackground: const Color(0xFFB8D7B1),
                            onTap: onAsset,
                          ),
                          const SizedBox(height: 8),
                          _Choice(
                            progress: choiceProgress,
                            start: .22,
                            icon: Icons.trending_down,
                            label: 'A liability'.tr(context),
                            subtitle: 'Something you owe'.tr(context),
                            iconColor: const Color(0xFF754424),
                            iconBackground: const Color(0xFFF0D7B9),
                            onTap: onLiability,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Divider(
                  height: 1,
                  color: colors.onPrimary.withValues(alpha: .14 * progress),
                ),
              ],
              SizedBox(
                key: toggleKey,
                child: TextButton(
                  onPressed: onClose,
                  style: TextButton.styleFrom(
                    foregroundColor: Color.lerp(
                      colors.onPrimary,
                      colors.primary,
                      .2 * progress,
                    ),
                    textStyle: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.lerp(
                        FontWeight.w600,
                        FontWeight.w400,
                        progress,
                      ),
                    ),
                    minimumSize: Size(width, buttonHeight),
                    alignment: AlignmentDirectional.centerStart,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: Row(
                    children: <Widget>[
                      Transform.rotate(
                        angle: progress * .785398,
                        child: const Icon(Icons.add, size: 20),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: progress == 0
                            ? Text('Add holding'.tr(context))
                            : Stack(
                                children: <Widget>[
                                  Opacity(
                                    opacity: 1 - progress,
                                    child: Text('Add holding'.tr(context)),
                                  ),
                                  Opacity(
                                    opacity: progress,
                                    child: Text('Close'.tr(context)),
                                  ),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.progress,
    required this.start,
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.iconColor,
    required this.iconBackground,
    required this.onTap,
  });

  final double progress;
  final double start;
  final IconData icon;
  final String label;
  final String subtitle;
  final Color iconColor;
  final Color iconBackground;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final Color foreground = Theme.of(context).colorScheme.onPrimary;
    return Opacity(
      opacity: Interval(start, .9, curve: Curves.easeOut).transform(progress),
      child: Material(
        color: foreground.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(13),
        child: ListTile(
          minTileHeight: 66,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
          leading: DecoratedBox(
            decoration: BoxDecoration(
              color: iconBackground,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Icon(icon, size: 20, color: iconColor),
            ),
          ),
          title: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: foreground, fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            subtitle,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: foreground, fontSize: 10.5),
          ),
          horizontalTitleGap: 12,
          onTap: onTap,
        ),
      ),
    );
  }
}
