import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'app_style.dart';

Color appDialogBarrierColor(BuildContext context) {
  if (AppStyle.of(context).isOledDark) return const Color(0xAA000000);
  return Theme.of(context).brightness == Brightness.dark
      ? const Color(0xAA10231B)
      : const Color(0x7310231B);
}

Color appDialogBackgroundColor(BuildContext context) {
  final ColorScheme colors = Theme.of(context).colorScheme;
  return AppStyle.of(context).isOledDark
      ? colors.surfaceContainerLow
      : colors.surface;
}

class AppCard extends StatelessWidget {
  const AppCard({
    required this.child,
    this.color,
    this.shape,
    this.clipBehavior,
    super.key,
  });

  final Widget child;
  final Color? color;
  final ShapeBorder? shape;
  final Clip? clipBehavior;

  @override
  Widget build(BuildContext context) => AppSurface(
    child: Card(
      color: AppStyle.of(context).isEnhanced ? Colors.transparent : color,
      shape: shape,
      clipBehavior: clipBehavior,
      child: child,
    ),
  );
}

/// Opt-in depth and bounded backdrop blur; Original keeps its existing child.
class AppSurface extends StatelessWidget {
  const AppSurface({
    required this.child,
    this.radius = 20,
    this.hero = false,
    this.control = false,
    this.tint,
    super.key,
  });

  final Widget child;
  final double radius;
  final bool hero;
  final bool control;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final AppStyle style = AppStyle.of(context);
    if (!style.isEnhanced) return child;
    final ColorScheme colors = Theme.of(context).colorScheme;
    final bool dark = colors.brightness == Brightness.dark;
    final BorderRadius borderRadius = BorderRadius.circular(radius);
    final List<Color> fills;
    if (tint case final Color accent) {
      fills = <Color>[
        Color.alphaBlend(
          accent.withValues(alpha: .20),
          colors.surfaceContainerLowest,
        ),
        Color.alphaBlend(
          accent.withValues(alpha: .08),
          colors.surfaceContainerLow,
        ),
      ];
    } else if (style.isGlass && style.isOledDark) {
      fills = <Color>[
        colors.surfaceContainerHigh.withValues(alpha: .76),
        colors.surfaceContainerLowest.withValues(alpha: .74),
        colors.surfaceContainerLow.withValues(alpha: .68),
      ];
    } else if (style.isGlass) {
      fills = dark
          ? const <Color>[
              Color(0xD72D4B3E),
              Color(0xD11C322A),
              Color(0xE2243C33),
            ]
          : const <Color>[
              Color(0xE8F7FAF1),
              Color(0xDCECF5E9),
              Color(0xE6E0EDE2),
            ];
    } else {
      fills = dark
          ? <Color>[
              hero
                  ? colors.surfaceContainerLow
                  : Color.lerp(
                      colors.surfaceContainerLow,
                      colors.onSurface,
                      .02,
                    )!,
              if (hero)
                style.isOledDark
                    ? colors.surfaceContainerLowest
                    : colors.surface
              else
                colors.surfaceContainerLow,
            ]
          : <Color>[colors.surfaceContainerLowest, colors.surfaceContainerLow];
    }
    final Color rim = style.isGlass && !style.isOledDark
        ? (dark ? const Color(0x5CE2FAEB) : const Color(0xC9FCFFF9))
        : Color.lerp(colors.outlineVariant, colors.primary, .18)!;
    final BoxDecoration decoration = BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: fills,
      ),
      borderRadius: borderRadius,
      border: Border.all(color: rim),
    );
    final List<BoxShadow> shadows = <BoxShadow>[
      BoxShadow(
        color: Colors.black.withValues(alpha: dark ? .21 : .06),
        blurRadius: control ? 4 : 20,
        offset: Offset(0, control ? 2 : 8),
      ),
    ];
    if (!style.isGlass || tint != null) {
      return DecoratedBox(
        decoration: decoration.copyWith(boxShadow: shadows),
        child: child,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: borderRadius, boxShadow: shadows),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: control ? 14 : 20,
            sigmaY: control ? 14 : 20,
          ),
          child: DecoratedBox(decoration: decoration, child: child),
        ),
      ),
    );
  }
}

/// An opaque backdrop with optional ambient glass lighting.
class AppThemeBackground extends StatelessWidget {
  const AppThemeBackground({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final AppStyle style = AppStyle.of(context);
    final bool ambientGlass = style.isGlass && !style.isOledDark;
    final ColorScheme colors = Theme.of(context).colorScheme;
    final bool dark = colors.brightness == Brightness.dark;
    final List<(Alignment, Color)> lights = dark
        ? const <(Alignment, Color)>[
            (Alignment(-1, -.8), Color(0x497AAC8F)),
            (Alignment(1, .2), Color(0x3D6CA49D)),
            (Alignment(-.5, 1), Color(0x236A8B67)),
          ]
        : const <(Alignment, Color)>[
            (Alignment(-1, -.8), Color(0x47A5C6AE)),
            (Alignment(1, .2), Color(0x60B3D6CC)),
            (Alignment(-.5, 1), Color(0x38DADCB8)),
          ];
    return ColoredBox(
      color: colors.surface,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Positioned.fill(
            child: ambientGlass
                ? RepaintBoundary(
                    child: IgnorePointer(
                      child: Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          for (final (Alignment center, Color color) in lights)
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: RadialGradient(
                                  center: center,
                                  radius: 1.1,
                                  colors: <Color>[
                                    color,
                                    color.withValues(alpha: 0),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          child,
        ],
      ),
    );
  }
}

class AppPageTransitionsTheme extends PageTransitionsTheme {
  const AppPageTransitionsTheme({required super.builders});

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => super.buildTransitions<T>(
    route,
    context,
    animation,
    secondaryAnimation,
    AppThemeBackground(child: child),
  );
}

Widget appButtonSheen(
  BuildContext context,
  Set<WidgetState> states,
  Widget? child,
) {
  if (states.contains(WidgetState.disabled)) {
    return child ?? const SizedBox.shrink();
  }
  final Widget button = context.widget;
  final OutlinedBorder shape =
      (button is ButtonStyleButton
          ? button.style?.shape?.resolve(states)
          : null) ??
      FilledButtonTheme.of(context).style?.shape?.resolve(states) ??
      const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
      );
  return DecoratedBox(
    decoration: ShapeDecoration(
      shape: shape,
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const <double>[0, .55, 1],
        colors: <Color>[
          Colors.white.withValues(
            alpha: states.contains(WidgetState.hovered) ? .18 : .12,
          ),
          Colors.transparent,
          Colors.black.withValues(
            alpha: states.contains(WidgetState.pressed) ? .14 : .08,
          ),
        ],
      ),
    ),
    child: child,
  );
}
