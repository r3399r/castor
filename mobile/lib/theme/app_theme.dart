import 'package:flutter/material.dart';

import 'tokens.dart';

/// The app's single [ThemeData], built from [SpiritColors] and friends.
///
/// Material 3, but with most of its opinions replaced: the product is a
/// warm fantasy world with a flat, painted look, and M3's default tonal
/// elevation paints a purple-tinted overlay on every surface. So the
/// scheme's greens and creams are stated rather than derived from a seed,
/// surfaces are given `surfaceTintColor: transparent`, and elevation is
/// expressed with the shadow ladder where it is wanted at all.
///
/// Light only, deliberately. The web has no dark theme -- the cream and
/// deep-teal pairing *is* the design -- and a generated dark scheme would
/// be a second, unreviewed look rather than a feature.
ThemeData buildAppTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.light,
    primary: SpiritColors.canopy,
    onPrimary: SpiritColors.onDark,
    primaryContainer: SpiritColors.forest,
    onPrimaryContainer: SpiritColors.onDark,
    secondary: SpiritColors.teal,
    onSecondary: SpiritColors.onDark,
    secondaryContainer: SpiritColors.infoSoft,
    onSecondaryContainer: SpiritColors.forest,
    tertiary: SpiritColors.gold,
    onTertiary: SpiritColors.goldInk,
    tertiaryContainer: SpiritColors.goldSoft,
    onTertiaryContainer: SpiritColors.goldInk,
    error: SpiritColors.danger,
    onError: SpiritColors.dangerOn,
    errorContainer: SpiritColors.dangerSoft,
    onErrorContainer: SpiritColors.dangerText,
    surface: SpiritColors.cream,
    onSurface: SpiritColors.ink,
    surfaceContainerLowest: SpiritColors.paper,
    surfaceContainerLow: SpiritColors.paper,
    surfaceContainer: SpiritColors.cream,
    surfaceContainerHigh: SpiritColors.mist,
    surfaceContainerHighest: SpiritColors.mist,
    onSurfaceVariant: SpiritColors.muted,
    outline: SpiritColors.line,
    outlineVariant: SpiritColors.mist,
    inverseSurface: SpiritColors.forest,
    onInverseSurface: SpiritColors.onDark,
    shadow: SpiritColors.forest,
    scrim: SpiritColors.overlay,
  );

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: SpiritColors.cream,
    // The webapp's stack is Inter for Latin with 'Taipei Sans TC Beta' after
    // it for Chinese. Naming no family here lets each platform use its own
    // CJK face -- Noto Sans CJK on Android, PingFang TC on iOS -- which is
    // the right answer for a Traditional Chinese interface and the one a
    // bundled Latin-first font would get wrong: Inter has no CJK coverage,
    // so every Chinese glyph would fall back anyway, and pinning the
    // fallback would mean shipping a 10MB font to replace a system one that
    // is already correct.
    splashFactory: InkSparkle.splashFactory,
    visualDensity: VisualDensity.standard,
  );

  final textTheme = base.textTheme.apply(
    bodyColor: SpiritColors.ink,
    displayColor: SpiritColors.canopy,
  );

  return base.copyWith(
    textTheme: textTheme.copyWith(
      displaySmall: const TextStyle(
        fontSize: SpiritText.displaySm,
        fontWeight: FontWeight.w700,
        height: SpiritText.leadingTight,
        color: SpiritColors.canopy,
      ),
      headlineLarge: const TextStyle(
        fontSize: SpiritText.title,
        fontWeight: FontWeight.w700,
        height: SpiritText.leadingTight,
        color: SpiritColors.canopy,
      ),
      headlineMedium: const TextStyle(
        fontSize: SpiritText.character,
        fontWeight: FontWeight.w700,
        height: SpiritText.leadingCompact,
        color: SpiritColors.canopy,
      ),
      headlineSmall: const TextStyle(
        fontSize: SpiritText.section,
        fontWeight: FontWeight.w700,
        height: SpiritText.leadingSnug,
        color: SpiritColors.canopy,
      ),
      titleLarge: const TextStyle(
        fontSize: SpiritText.heading,
        fontWeight: FontWeight.w700,
        height: SpiritText.leadingSnug,
        color: SpiritColors.ink,
      ),
      titleMedium: const TextStyle(
        fontSize: SpiritText.reading,
        fontWeight: FontWeight.w600,
        height: SpiritText.leadingComfortable,
        color: SpiritColors.ink,
      ),
      titleSmall: const TextStyle(
        fontSize: SpiritText.subtitle,
        fontWeight: FontWeight.w600,
        height: SpiritText.leadingComfortable,
        color: SpiritColors.ink,
      ),
      bodyLarge: const TextStyle(
        fontSize: SpiritText.reading,
        height: SpiritText.leadingRelaxed,
        color: SpiritColors.ink,
      ),
      bodyMedium: const TextStyle(
        fontSize: SpiritText.body,
        height: SpiritText.leadingNormal,
        color: SpiritColors.inkSoft,
      ),
      bodySmall: const TextStyle(
        fontSize: SpiritText.small,
        height: SpiritText.leadingNormal,
        color: SpiritColors.muted,
      ),
      labelLarge: const TextStyle(
        fontSize: SpiritText.small,
        fontWeight: FontWeight.w700,
        height: SpiritText.leadingNormal,
      ),
      labelMedium: const TextStyle(
        fontSize: SpiritText.label,
        fontWeight: FontWeight.w600,
        height: SpiritText.leadingNormal,
        color: SpiritColors.muted,
      ),
      labelSmall: const TextStyle(
        fontSize: SpiritText.caption,
        fontWeight: FontWeight.w600,
        height: SpiritText.leadingNormal,
        color: SpiritColors.muted,
      ),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: SpiritColors.canopy,
      foregroundColor: SpiritColors.onDark,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: SpiritColors.onDark,
        fontSize: SpiritText.reading,
        fontWeight: FontWeight.w700,
      ),
    ),
    cardTheme: CardThemeData(
      color: SpiritColors.paper,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SpiritRadius.card),
        side: const BorderSide(color: SpiritColors.line),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: SpiritColors.line,
      thickness: 1,
      space: 1,
    ),
    // The web's `.sp-button--primary`: canopy green, cream text, a 12px
    // radius and a 42px minimum height. `elevation: 0` because the look is
    // flat; the press feedback is a scale, which `SpiritButton` applies.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: SpiritColors.canopy,
        foregroundColor: SpiritColors.onDark,
        disabledBackgroundColor: SpiritColors.canopy.withValues(alpha: 0.45),
        disabledForegroundColor: SpiritColors.onDark.withValues(alpha: 0.7),
        minimumSize: const Size(0, SpiritSizes.controlMd),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
        textStyle: const TextStyle(
          fontSize: SpiritText.small,
          fontWeight: FontWeight.w700,
          height: SpiritText.leadingNormal,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SpiritRadius.control),
        ),
        elevation: 0,
      ),
    ),
    // `.sp-button--secondary`.
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: SpiritColors.paper,
        foregroundColor: SpiritColors.canopy,
        minimumSize: const Size(0, SpiritSizes.controlMd),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
        side: const BorderSide(color: SpiritColors.line),
        textStyle: const TextStyle(
          fontSize: SpiritText.small,
          fontWeight: FontWeight.w700,
          height: SpiritText.leadingNormal,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SpiritRadius.control),
        ),
      ),
    ),
    // `.sp-button--ghost`.
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: SpiritColors.canopy,
        minimumSize: const Size(0, SpiritSizes.controlMd),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
        textStyle: const TextStyle(
          fontSize: SpiritText.small,
          fontWeight: FontWeight.w700,
          height: SpiritText.leadingNormal,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SpiritRadius.control),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: SpiritColors.paper,
      hintStyle: const TextStyle(color: SpiritColors.mutedSoft),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(SpiritRadius.control),
        borderSide: const BorderSide(color: SpiritColors.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(SpiritRadius.control),
        borderSide: const BorderSide(color: SpiritColors.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(SpiritRadius.control),
        borderSide: const BorderSide(color: SpiritColors.teal, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(SpiritRadius.control),
        borderSide: const BorderSide(color: SpiritColors.danger),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: SpiritColors.paper,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SpiritRadius.panel),
      ),
      titleTextStyle: const TextStyle(
        fontSize: SpiritText.heading,
        fontWeight: FontWeight.w700,
        color: SpiritColors.canopy,
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: SpiritColors.paper,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(SpiritRadius.panel),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: SpiritColors.forest,
      contentTextStyle: const TextStyle(
        color: SpiritColors.onDark,
        fontSize: SpiritText.small,
      ),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SpiritRadius.control),
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: SpiritColors.teal,
      linearTrackColor: SpiritColors.mist,
      circularTrackColor: SpiritColors.mist,
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: SpiritColors.teal,
      inactiveTrackColor: SpiritColors.mist,
      thumbColor: SpiritColors.canopy,
      overlayColor: SpiritColors.focusRing,
    ),
    tabBarTheme: const TabBarThemeData(
      labelColor: SpiritColors.canopy,
      unselectedLabelColor: SpiritColors.muted,
      indicatorColor: SpiritColors.gold,
      dividerColor: SpiritColors.line,
      labelStyle: TextStyle(
        fontSize: SpiritText.small,
        fontWeight: FontWeight.w700,
      ),
      unselectedLabelStyle: TextStyle(
        fontSize: SpiritText.small,
        fontWeight: FontWeight.w600,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: SpiritColors.mist,
      side: BorderSide.none,
      labelStyle: const TextStyle(
        fontSize: SpiritText.caption,
        fontWeight: FontWeight.w600,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SpiritRadius.small),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: SpiritColors.forest,
        borderRadius: BorderRadius.circular(SpiritRadius.small),
      ),
      textStyle: const TextStyle(
        color: SpiritColors.onDark,
        fontSize: SpiritText.caption,
      ),
    ),
  );
}
