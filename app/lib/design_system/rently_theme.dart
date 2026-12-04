import 'package:flutter/material.dart';

class RentlyPalette {
  const RentlyPalette._();

  static const evergreen = Color(0xFF0C4A42);
  static const evergreenDeep = Color(0xFF00322C);
  static const evergreenLight = Color(0xFFB5EEE2);
  static const warmNeutral = Color(0xFFFAF9F7);
  static const warmSurface = Color(0xFFF4F3F1);
  static const gold = Color(0xFF735C00);
  static const goldLight = Color(0xFFFFE088);
  static const darkBackground = Color(0xFF111715);
  static const darkSurface = Color(0xFF1A211E);
  static const darkSurfaceRaised = Color(0xFF232B27);
}

class RentlySpacing {
  const RentlySpacing._();

  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
}

class RentlyRadii {
  const RentlyRadii._();

  static const sm = 10.0;
  static const md = 14.0;
  static const lg = 20.0;
}

class RentlyTheme {
  const RentlyTheme._();

  static ThemeData get light => _buildTheme(
    brightness: Brightness.light,
    colorScheme: const ColorScheme.light(
      primary: RentlyPalette.evergreen,
      onPrimary: Colors.white,
      primaryContainer: RentlyPalette.evergreenLight,
      onPrimaryContainer: Color(0xFF144F47),
      secondary: RentlyPalette.gold,
      onSecondary: Colors.white,
      secondaryContainer: RentlyPalette.goldLight,
      onSecondaryContainer: Color(0xFF574500),
      tertiary: Color(0xFF006B5A),
      onTertiary: Colors.white,
      error: Color(0xFFBA1A1A),
      onError: Colors.white,
      surface: RentlyPalette.warmNeutral,
      onSurface: Color(0xFF1A1C1B),
      onSurfaceVariant: Color(0xFF404946),
      outline: Color(0xFF707976),
      outlineVariant: Color(0xFFBFC8C5),
    ),
    background: RentlyPalette.warmNeutral,
    surface: Colors.white,
    surfaceRaised: RentlyPalette.warmSurface,
  );

  static ThemeData get dark => _buildTheme(
    brightness: Brightness.dark,
    colorScheme: const ColorScheme.dark(
      primary: Color(0xFF99D1C6),
      onPrimary: Color(0xFF003730),
      primaryContainer: RentlyPalette.evergreen,
      onPrimaryContainer: RentlyPalette.evergreenLight,
      secondary: Color(0xFFE9C349),
      onSecondary: Color(0xFF3D3000),
      secondaryContainer: Color(0xFF574500),
      onSecondaryContainer: RentlyPalette.goldLight,
      tertiary: Color(0xFF64DCC4),
      onTertiary: Color(0xFF00382F),
      error: Color(0xFFFFB4AB),
      onError: Color(0xFF690005),
      surface: RentlyPalette.darkSurface,
      onSurface: Color(0xFFE3E2E0),
      onSurfaceVariant: Color(0xFFC1C9C5),
      outline: Color(0xFF89938E),
      outlineVariant: Color(0xFF414A46),
    ),
    background: RentlyPalette.darkBackground,
    surface: RentlyPalette.darkSurface,
    surfaceRaised: RentlyPalette.darkSurfaceRaised,
  );

  static ThemeData _buildTheme({
    required Brightness brightness,
    required ColorScheme colorScheme,
    required Color background,
    required Color surface,
    required Color surfaceRaised,
  }) {
    final textTheme = _textTheme(colorScheme);
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(RentlyRadii.md),
      borderSide: BorderSide(color: colorScheme.outlineVariant),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: background,
      textTheme: textTheme,
      visualDensity: VisualDensity.adaptivePlatformDensity,
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: colorScheme.onSurface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: textTheme.titleLarge,
      ),
      cardTheme: CardThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(RentlyRadii.lg),
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: RentlySpacing.lg,
          vertical: RentlySpacing.md,
        ),
        border: outline,
        enabledBorder: outline,
        focusedBorder: outline.copyWith(
          borderSide: BorderSide(color: colorScheme.primary, width: 2),
        ),
        errorBorder: outline.copyWith(
          borderSide: BorderSide(color: colorScheme.error),
        ),
        focusedErrorBorder: outline.copyWith(
          borderSide: BorderSide(color: colorScheme.error, width: 2),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: RentlySpacing.lg),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(RentlyRadii.md),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: RentlySpacing.lg),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(RentlyRadii.md),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: RentlySpacing.lg),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(RentlyRadii.md),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          textStyle: textTheme.labelLarge,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: colorScheme.primaryContainer,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => textTheme.labelSmall?.copyWith(
            color: states.contains(WidgetState.selected)
                ? colorScheme.onSurface
                : colorScheme.onSurfaceVariant,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surfaceRaised,
        selectedColor: colorScheme.primaryContainer,
        side: BorderSide(color: colorScheme.outlineVariant),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(RentlyRadii.sm),
        ),
        labelStyle: textTheme.labelMedium,
      ),
      dividerTheme: DividerThemeData(
        color: colorScheme.outlineVariant,
        space: RentlySpacing.lg,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
        linearTrackColor: colorScheme.primaryContainer,
      ),
    );
  }

  static TextTheme _textTheme(ColorScheme colors) {
    const bodyFont = 'Inter';
    const headingFont = 'Plus Jakarta Sans';
    final onSurface = colors.onSurface;
    final onSurfaceVariant = colors.onSurfaceVariant;

    return TextTheme(
      displayLarge: TextStyle(
        fontFamily: headingFont,
        fontSize: 40,
        height: 1.2,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.8,
        color: onSurface,
      ),
      displayMedium: TextStyle(
        fontFamily: headingFont,
        fontSize: 30,
        height: 1.27,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.6,
        color: onSurface,
      ),
      displaySmall: TextStyle(
        fontFamily: headingFont,
        fontSize: 26,
        height: 1.23,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        color: onSurface,
      ),
      headlineLarge: TextStyle(
        fontFamily: headingFont,
        fontSize: 28,
        height: 1.29,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.42,
        color: onSurface,
      ),
      headlineMedium: TextStyle(
        fontFamily: headingFont,
        fontSize: 22,
        height: 1.27,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
        color: onSurface,
      ),
      headlineSmall: TextStyle(
        fontFamily: headingFont,
        fontSize: 20,
        height: 1.3,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        color: onSurface,
      ),
      titleLarge: TextStyle(
        fontFamily: headingFont,
        fontSize: 18,
        height: 1.33,
        fontWeight: FontWeight.w600,
        color: onSurface,
      ),
      titleMedium: TextStyle(
        fontFamily: bodyFont,
        fontSize: 16,
        height: 1.5,
        fontWeight: FontWeight.w600,
        color: onSurface,
      ),
      titleSmall: TextStyle(
        fontFamily: bodyFont,
        fontSize: 14,
        height: 1.43,
        fontWeight: FontWeight.w600,
        color: onSurface,
      ),
      bodyLarge: TextStyle(
        fontFamily: bodyFont,
        fontSize: 16,
        height: 1.5,
        color: onSurface,
      ),
      bodyMedium: TextStyle(
        fontFamily: bodyFont,
        fontSize: 14,
        height: 1.43,
        color: onSurface,
      ),
      bodySmall: TextStyle(
        fontFamily: bodyFont,
        fontSize: 12,
        height: 1.5,
        color: onSurfaceVariant,
      ),
      labelLarge: TextStyle(
        fontFamily: bodyFont,
        fontSize: 14,
        height: 1.43,
        fontWeight: FontWeight.w600,
        color: onSurface,
      ),
      labelMedium: TextStyle(
        fontFamily: bodyFont,
        fontSize: 13,
        height: 1.23,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.13,
        color: onSurfaceVariant,
      ),
      labelSmall: TextStyle(
        fontFamily: bodyFont,
        fontSize: 11,
        height: 1.27,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.44,
        color: onSurfaceVariant,
      ),
    );
  }
}
