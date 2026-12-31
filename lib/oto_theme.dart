import 'package:material_ui/material_ui.dart';

import 'dashboard_common.dart';

/// A single dark visual system for login, customer, wash and admin screens.
/// Matches the draws app's navy layers, gold primary actions and outlined
/// secondary actions, while preserving OtoWash's cyan brand accent.
ThemeData buildOtoWashTheme(String fontFamily) {
  final actionText = TextStyle(
    fontFamily: fontFamily,
    fontSize: 15,
    fontWeight: FontWeight.w700,
  );
  final actionShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(10),
  );
  final cardShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(18),
    side: const BorderSide(color: dashboardOutline),
  );
  final fieldBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: const BorderSide(color: dashboardControlOutline),
  );
  final focusBorder = fieldBorder.copyWith(
    borderSide: const BorderSide(color: dashboardBlue, width: 2),
  );

  return ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: dashboardBlue,
      brightness: Brightness.dark,
      primary: dashboardGold,
      onPrimary: dashboardNavy,
      primaryContainer: dashboardPanelRaised,
      onPrimaryContainer: dashboardGold,
      secondary: dashboardBlue,
      onSecondary: dashboardNavy,
      secondaryContainer: dashboardPanelRaised,
      onSecondaryContainer: dashboardBlue,
      tertiary: dashboardSuccess,
      onTertiary: dashboardNavy,
      surface: dashboardPanel,
      onSurface: dashboardText,
      onSurfaceVariant: dashboardMuted,
      surfaceContainer: dashboardPanel,
      surfaceContainerHigh: dashboardPanelRaised,
      surfaceContainerHighest: dashboardPanelRaised,
      outline: dashboardOutline,
      outlineVariant: dashboardOutline,
      error: dashboardDanger,
      onError: dashboardNavy,
    ),
    scaffoldBackgroundColor: dashboardSand,
    fontFamily: fontFamily,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    visualDensity: VisualDensity.standard,
    textTheme:
        TextTheme(
          displayLarge: const TextStyle(
            fontSize: 36,
            fontWeight: FontWeight.w800,
          ),
          headlineLarge: const TextStyle(
            fontSize: 29,
            fontWeight: FontWeight.w800,
          ),
          headlineMedium: const TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w800,
          ),
          headlineSmall: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
          ),
          titleLarge: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
          titleMedium: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
          titleSmall: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
          bodyLarge: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
          bodyMedium: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
          ),
          bodySmall: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          labelLarge: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
          labelMedium: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
          labelSmall: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ).apply(
          fontFamily: fontFamily,
          bodyColor: dashboardText,
          displayColor: dashboardText,
        ),
    appBarTheme: AppBarTheme(
      backgroundColor: dashboardNavy,
      foregroundColor: dashboardText,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleTextStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 20,
        fontWeight: FontWeight.w800,
        color: dashboardText,
      ),
    ),
    cardTheme: CardThemeData(
      color: dashboardPanel,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 6),
      shape: cardShape,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dashboardPanelRaised,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      labelStyle: const TextStyle(
        color: dashboardMuted,
        fontWeight: FontWeight.w600,
      ),
      hintStyle: const TextStyle(color: dashboardMuted),
      prefixIconColor: dashboardBlue,
      suffixIconColor: dashboardMuted,
      border: fieldBorder,
      enabledBorder: fieldBorder,
      focusedBorder: focusBorder,
      errorBorder: fieldBorder.copyWith(
        borderSide: const BorderSide(color: dashboardDanger),
      ),
      focusedErrorBorder: fieldBorder.copyWith(
        borderSide: const BorderSide(color: dashboardDanger, width: 2),
      ),
      errorStyle: const TextStyle(
        color: dashboardDanger,
        fontWeight: FontWeight.w700,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: dashboardGold,
        foregroundColor: dashboardNavy,
        disabledBackgroundColor: dashboardPanelRaised,
        disabledForegroundColor: dashboardMuted.withValues(alpha: .65),
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        shape: actionShape,
        textStyle: actionText,
        animationDuration: const Duration(milliseconds: 150),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: dashboardGold,
        foregroundColor: dashboardNavy,
        elevation: 0,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        shape: actionShape,
        textStyle: actionText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: dashboardPanelRaised,
        foregroundColor: dashboardText,
        side: const BorderSide(color: dashboardControlOutline),
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        shape: actionShape,
        textStyle: actionText,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: dashboardBlue,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        shape: actionShape,
        textStyle: actionText,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: dashboardText,
        minimumSize: const Size(48, 48),
        shape: actionShape,
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: dashboardGold,
      foregroundColor: dashboardNavy,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: dashboardNavy,
      indicatorColor: dashboardGold,
      indicatorShape: actionShape,
      elevation: 0,
      height: 70,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontFamily: fontFamily,
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: states.contains(WidgetState.selected)
              ? dashboardGold
              : dashboardMuted,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? dashboardNavy
              : dashboardMuted,
          size: 24,
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dashboardPanel,
      surfaceTintColor: Colors.transparent,
      shape: cardShape,
      titleTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: dashboardText,
        fontSize: 22,
        fontWeight: FontWeight.w800,
      ),
      contentTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: dashboardText,
        fontSize: 15,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: dashboardPanelRaised,
      contentTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: dashboardText,
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
    ),
    dividerColor: dashboardOutline,
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: dashboardBlue,
    ),
    useMaterial3: true,
  );
}
