import 'package:flutter/material.dart';

import '../../domain/model/release_notes.dart';
import '../../l10n/app_localizations.dart';
import '../theme/app_material.dart';
import '../theme/app_style.dart';
import '../theme/motion.dart';

/// Vector Okanzo brand emblem matching `marketing/icon.svg`.
class OkanzoMark extends StatelessWidget {
  const OkanzoMark({this.size = 26, this.semanticLabel, super.key});

  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final Widget painted = CustomPaint(
      size: Size.square(size),
      painter: _OkanzoMarkPainter(dark: dark),
    );
    if (semanticLabel == null) {
      return ExcludeSemantics(child: painted);
    }
    return Semantics(image: true, label: semanticLabel, child: painted);
  }
}

class _OkanzoMarkPainter extends CustomPainter {
  const _OkanzoMarkPainter({required this.dark});

  final bool dark;

  static const Color _gradientStart = Color(0xFF0E6B50);
  static const Color _gradientEnd = Color(0xFF195824);

  @override
  void paint(Canvas canvas, Size size) {
    final double s = size.shortestSide / 108.0;
    final Rect bounds = Offset.zero & Size.square(size.shortestSide);
    final RRect tile = RRect.fromRectAndRadius(
      bounds,
      Radius.circular(24.0 * s),
    );

    final Paint bgPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[_gradientStart, _gradientEnd],
      ).createShader(bounds);
    canvas.drawRRect(tile, bgPaint);

    // Subtle rim keeps the deep-sage tile crisp against dark Midnight surfaces.
    final Paint rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = Colors.white.withValues(alpha: dark ? 0.16 : 0.08);
    canvas.drawRRect(tile.deflate(0.5), rimPaint);

    final Paint strokePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8.5 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final Path trendPath = Path()
      ..moveTo(26.0 * s, 74.0 * s)
      ..lineTo(46.0 * s, 54.0 * s)
      ..lineTo(59.0 * s, 62.0 * s)
      ..lineTo(82.0 * s, 36.0 * s);
    canvas.drawPath(trendPath, strokePaint);

    final Path arrowPath = Path()
      ..moveTo(67.0 * s, 35.0 * s)
      ..lineTo(83.0 * s, 35.0 * s)
      ..lineTo(83.0 * s, 51.0 * s);
    canvas.drawPath(arrowPath, strokePaint);

    final Paint dotPaint = Paint()..color = Colors.white;
    canvas.drawCircle(Offset(26.0 * s, 74.0 * s), 6.0 * s, dotPaint);
  }

  @override
  bool shouldRepaint(_OkanzoMarkPainter oldDelegate) =>
      oldDelegate.dark != dark;
}

/// Branded vault emblem with corner lock badge for [LockScreen].
class OkanzoVaultMark extends StatelessWidget {
  const OkanzoVaultMark({this.size = 72, super.key});

  final double size;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final bool dark = colors.brightness == Brightness.dark;
    final double badgeSize = size * (28 / 72);
    final double badgeOffset = -(size * (6 / 72));
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          OkanzoMark(
            key: const ValueKey<String>('lock-brand-mark'),
            size: size,
          ),
          PositionedDirectional(
            end: badgeOffset,
            bottom: badgeOffset,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                shape: BoxShape.circle,
                border: Border.all(color: colors.surface, width: 2.2),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? 0.32 : 0.12),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: SizedBox(
                width: badgeSize,
                height: badgeSize,
                child: Icon(
                  Icons.lock_outline,
                  size: badgeSize * 0.52,
                  color: colors.primary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Quiet footer colophon shown below the root Settings category card.
class OkanzoSettingsColophon extends StatelessWidget {
  const OkanzoSettingsColophon({
    this.version = AppReleaseNotes.currentVersion,
    super.key,
  });

  final String version;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool enhanced = AppStyle.of(context).isEnhanced;
    return AppSurface(
      radius: 16,
      child: DecoratedBox(
        key: const ValueKey<String>('settings-brand-colophon'),
        decoration: BoxDecoration(
          color: enhanced ? Colors.transparent : colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          border: enhanced ? null : Border.all(color: colors.outlineVariant),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: <Widget>[
              const OkanzoMark(size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text.rich(
                      TextSpan(
                        children: <InlineSpan>[
                          TextSpan(
                            text: 'Okanzo'.tr(context),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: colors.onSurface,
                            ),
                          ),
                          TextSpan(
                            text: ' · v$version',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Private by design. Stored on your device.'.tr(context),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showOkanzoAboutDialog(
  BuildContext context, {
  String version = AppReleaseNotes.currentVersion,
}) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext dialogContext) =>
        OkanzoAboutDialog(version: version),
  );
}

/// Branded identity dialog for `Settings → About → Okanzo`.
class OkanzoAboutDialog extends StatelessWidget {
  const OkanzoAboutDialog({
    this.version = AppReleaseNotes.currentVersion,
    super.key,
  });

  final String version;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final MaterialLocalizations material = MaterialLocalizations.of(context);
    final String legalese = 'Version {version} · Open source (MIT)'
        .tr(context)
        .replaceAll('{version}', version);

    return MotionDialogEntrance(
      child: AlertDialog(
        scrollable: true,
        contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const OkanzoMark(
                    key: ValueKey<String>('about-brand-mark'),
                    size: 48,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Okanzo'.tr(context),
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          legalese,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Text(
                    'Private by design. Stored on your device.'.tr(context),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () {
              showLicensePage(
                context: context,
                applicationName: 'Okanzo'.tr(context),
                applicationVersion: version,
                applicationIcon: const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: OkanzoMark(size: 48),
                ),
                applicationLegalese: legalese,
              );
            },
            child: Text(material.viewLicensesButtonLabel),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.of(context).pop(),
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              shape: const StadiumBorder(),
            ),
            child: Text(material.closeButtonLabel),
          ),
        ],
      ),
    );
  }
}
