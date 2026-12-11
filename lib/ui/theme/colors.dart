import 'package:flutter/material.dart';

ColorScheme _withSurfaceTones(ColorScheme colors) => colors.copyWith(
  surfaceContainer: Color.lerp(
    colors.surfaceContainerLow,
    colors.surfaceContainerHigh,
    .5,
  ),
  surfaceTint: colors.primary,
);

ColorScheme oledDarkColors(ColorScheme darkScheme, {required bool glass}) =>
    _withSurfaceTones(
      darkScheme.copyWith(
        surface: Colors.black,
        surfaceContainerLowest: glass
            ? const Color(0xFF18221F)
            : const Color(0xFF0F1110),
        surfaceContainerLow: glass
            ? const Color(0xFF1C2723)
            : const Color(0xFF151817),
        surfaceContainerHigh: glass
            ? const Color(0xFF29342E)
            : const Color(0xFF222724),
        surfaceContainerHighest: const Color(0xFF2D332F),
        outlineVariant: const Color(0xFF303732),
      ),
    );

final ColorScheme lightColors = _withSurfaceTones(
  const ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF355D46),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFDBE9D7),
    onPrimaryContainer: Color(0xFF254532),
    secondary: Color(0xFF566A5C),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFDBE9D7),
    onSecondaryContainer: Color(0xFF254532),
    tertiary: Color(0xFF546C76),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFCBE6FF),
    onTertiaryContainer: Color(0xFF001E30),
    error: Color(0xFFBA1A1A),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFFDAD6),
    onErrorContainer: Color(0xFF410002),
    surface: Color(0xFFFBF8F1),
    onSurface: Color(0xFF223028),
    surfaceContainerLowest: Color(0xFFFFFCF5),
    surfaceContainerLow: Color(0xFFF2ECE0),
    surfaceContainerHigh: Color(0xFFE5E5D6),
    surfaceContainerHighest: Color(0xFFDCE2D3),
    onSurfaceVariant: Color(0xFF4C5F50),
    outline: Color(0xFF6A7B6D),
    outlineVariant: Color(0xFFDFD6C6),
    inverseSurface: Color(0xFF2D3130),
    onInverseSurface: Color(0xFFEFF1EF),
    inversePrimary: Color(0xFFC1E1BD),
  ),
);

final ColorScheme darkColors = _withSurfaceTones(
  const ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFFC1E1BD),
    onPrimary: Color(0xFF1E3025),
    primaryContainer: Color(0xFF2C4236),
    onPrimaryContainer: Color(0xFFDBEBDB),
    secondary: Color(0xFFB8CFBB),
    onSecondary: Color(0xFF203329),
    secondaryContainer: Color(0xFF2C4236),
    onSecondaryContainer: Color(0xFFDBEBDB),
    tertiary: Color(0xFFA7C9D0),
    onTertiary: Color(0xFF1C343C),
    tertiaryContainer: Color(0xFF2D474E),
    onTertiaryContainer: Color(0xFFD1E7EB),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    errorContainer: Color(0xFF93000A),
    onErrorContainer: Color(0xFFFFDAD6),
    surface: Color(0xFF172220),
    onSurface: Color(0xFFE8F0E9),
    surfaceContainerLowest: Color(0xFF14201B),
    surfaceContainerLow: Color(0xFF20302A),
    surfaceContainerHigh: Color(0xFF293C32),
    surfaceContainerHighest: Color(0xFF263A30),
    onSurfaceVariant: Color(0xFF88A196),
    outline: Color(0xFF829A8B),
    outlineVariant: Color(0xFF2A3934),
    inverseSurface: Color(0xFFE0E3E1),
    onInverseSurface: Color(0xFF191C1B),
    inversePrimary: Color(0xFF3D6249),
  ),
);

final ColorScheme sculptedLightColors = _withSurfaceTones(
  lightColors.copyWith(
    surface: const Color(0xFFECE8DD),
    surfaceContainerLowest: const Color(0xFFFCF9F1),
    surfaceContainerLow: const Color(0xFFF3EDE2),
    surfaceContainerHigh: const Color(0xFFDCE3D3),
    surfaceContainerHighest: const Color(0xFFD6DDCE),
    onSurface: const Color(0xFF272F25),
    onSurfaceVariant: const Color(0xFF4C5C50),
    primary: const Color(0xFF3B6048),
    primaryContainer: const Color(0xFFD6E4D3),
    onPrimaryContainer: const Color(0xFF2A4936),
    secondaryContainer: const Color(0xFFD6E4D3),
    onSecondaryContainer: const Color(0xFF2A4936),
    outline: const Color(0xFF687966),
    outlineVariant: const Color(0xFFD5D5C6),
  ),
);

final ColorScheme sculptedDarkColors = _withSurfaceTones(
  darkColors.copyWith(
    surface: const Color(0xFF17231F),
    surfaceContainerLowest: const Color(0xFF172923),
    surfaceContainerLow: const Color(0xFF25372E),
    surfaceContainerHigh: const Color(0xFF304438),
    surfaceContainerHighest: const Color(0xFF354A3D),
    onSurface: const Color(0xFFECF1EA),
    onSurfaceVariant: const Color(0xFFA3B4A7),
    primary: const Color(0xFFC7E4BE),
    onPrimary: const Color(0xFF202F25),
    primaryContainer: const Color(0xFF30483B),
    onPrimaryContainer: const Color(0xFFE1EDE0),
    secondaryContainer: const Color(0xFF30483B),
    onSecondaryContainer: const Color(0xFFE1EDE0),
    outline: const Color(0xFF91A896),
    outlineVariant: const Color(0xFF43574A),
  ),
);

final ColorScheme glassLightColors = _withSurfaceTones(
  lightColors.copyWith(
    surface: const Color(0xFFEFF3EA),
    surfaceContainerLowest: const Color(0xFFF8FBF5),
    surfaceContainerLow: const Color(0xFFE9F0E5),
    surfaceContainerHigh: const Color(0xFFD9E7D8),
    surfaceContainerHighest: const Color(0xFFD4E1D2),
    onSurface: const Color(0xFF1A3027),
    onSurfaceVariant: const Color(0xFF435B51),
    primary: const Color(0xFF2F604B),
    primaryContainer: const Color(0xFFD5E7DA),
    onPrimaryContainer: const Color(0xFF254D3C),
    secondaryContainer: const Color(0xFFD5E7DA),
    onSecondaryContainer: const Color(0xFF254D3C),
    outline: const Color(0xFF5E776C),
    outlineVariant: const Color(0xFFCFDACD),
  ),
);

final ColorScheme glassDarkColors = _withSurfaceTones(
  darkColors.copyWith(
    surface: const Color(0xFF152622),
    surfaceContainerLowest: const Color(0xFF172B26),
    surfaceContainerLow: const Color(0xFF223830),
    surfaceContainerHigh: const Color(0xFF2C483E),
    surfaceContainerHighest: const Color(0xFF334D41),
    onSurface: const Color(0xFFEAF3EC),
    onSurfaceVariant: const Color(0xFFBCCEC2),
    primary: const Color(0xFFBCE1CA),
    onPrimary: const Color(0xFF172F25),
    primaryContainer: const Color(0xFF29473D),
    onPrimaryContainer: const Color(0xFFDEEFE4),
    secondaryContainer: const Color(0xFF29473D),
    onSecondaryContainer: const Color(0xFFDEEFE4),
    outline: const Color(0xFF8FAEA0),
    outlineVariant: const Color(0xFF3F594D),
  ),
);

// Semantic colors for positive (assets), non-alarmist warm terracotta
// liabilities, and the calm sage net-worth trend curve.
const Color positiveGreen = Color(0xFF3B674A);
const Color positiveGreenDark = Color(0xFFA8D4AE);
const Color negativeTerracotta = Color(0xFF8B492D);
const Color negativeTerracottaDark = Color(0xFFF1B594);
const Color trendSageLight = Color(0xFF3D6249);
const Color trendSageDark = Color(0xFFC1E1BD);
const Color negativeRed = Color(0xFFBA1A1A);
const Color negativeRedDark = Color(0xFFFFB4AB);

const List<Color> _assetChartColorsLight = <Color>[
  Color(0xFF365E43),
  Color(0xFF3C6C88),
  Color(0xFF966325),
  Color(0xFF765983),
  Color(0xFF667733),
  Color(0xFF87575D),
  Color(0xFF326E72),
  Color(0xFF86563C),
  Color(0xFF645A57),
  Color(0xFF4E7167),
  Color(0xFF777125),
  Color(0xFF8B5478),
];

const List<Color> _assetChartColorsDark = <Color>[
  Color(0xFF91BB97),
  Color(0xFF73A5CC),
  Color(0xFFE0B477),
  Color(0xFFC2A9DC),
  Color(0xFFB7C883),
  Color(0xFFD8A5A9),
  Color(0xFF8FC5C8),
  Color(0xFFD5A889),
  Color(0xFFAFADA3),
  Color(0xFF9CC8B5),
  Color(0xFFC4BD75),
  Color(0xFFD0A7C9),
];

const List<Color> _liabilityChartColorsLight = <Color>[
  negativeTerracotta,
  Color(0xFFA66D36),
  Color(0xFF984E64),
  Color(0xFF826127),
  Color(0xFF775459),
  Color(0xFFA2674F),
];

const List<Color> _liabilityChartColorsDark = <Color>[
  negativeTerracottaDark,
  Color(0xFFBF8B70),
  Color(0xFFEAA6AC),
  Color(0xFFE4C08A),
  Color(0xFFCA9B94),
  Color(0xFFD9A987),
];

Color assetChartColorAt(int index, {required bool dark}) {
  final List<Color> palette = dark
      ? _assetChartColorsDark
      : _assetChartColorsLight;
  return palette[index % palette.length];
}

Color liabilityChartColorAt(int index, {required bool dark}) {
  final List<Color> palette = dark
      ? _liabilityChartColorsDark
      : _liabilityChartColorsLight;
  return palette[index % palette.length];
}

// ---------------------------------------------------------------------------
// Midnight theme
// ---------------------------------------------------------------------------

/// Midnight keeps the fixed precision palette regardless of device appearance.
final ColorScheme midnightColors = darkColors;

/// Subdued, distinct category accents on the Midnight theme.
const List<Color> categoryPalette = <Color>[
  Color(0xFFB9D6B4),
  Color(0xFFA5C3D2),
  Color(0xFFDAC59A),
  Color(0xFFC2B5D5),
  Color(0xFFA7CFCC),
  Color(0xFFD6B49B),
  Color(0xFFD0B5C5),
  Color(0xFFADCABB),
  Color(0xFFB1C1DB),
  Color(0xFFDDB4AA),
];

Color categoryColorAt(int index) =>
    categoryPalette[index % categoryPalette.length];
