import 'package:material_ui/material_ui.dart';

import 'dashboard_common.dart';

/// Day and night palettes share the same component sizes.
/// Matches the draws app's navy layers, gold primary actions and outlined
/// secondary actions, while preserving OtoWashio's cyan brand accent.
ThemeData buildOtoWashTheme(String fontFamily,{bool light=false}) {
  final toneText = light ? const Color(0xFF10243D) : dashboardText;
  final toneMuted = light ? const Color(0xFF374C65) : dashboardMuted;
  final toneSand = light ? const Color(0xFFF0F4FA) : dashboardSand;
  final tonePanel = light ? const Color(0xFFFFFFFF) : dashboardPanel;
  final tonePanelRaised = light ? const Color(0xFFE6EFFA) : dashboardPanelRaised;
  final toneControlOutline = light ? const Color(0xFF445F7C) : dashboardControlOutline;
  final toneOutline = light ? const Color(0xFF617690) : dashboardOutline;
  final toneBlue = light ? const Color(0xFF005581) : dashboardBlue;
  final toneDanger = light ? const Color(0xFF9F1A22) : dashboardDanger;
  final toneSuccess = light ? const Color(0xFF075634) : dashboardSuccess;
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
    side: BorderSide(color: toneOutline),
  );
  final fieldBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(color: toneControlOutline),
  );
  final focusBorder = fieldBorder.copyWith(
    borderSide: BorderSide(color: toneBlue, width: 2),
  );

  final dim = light ? const Color(0x66122036) : const Color(0x8201060D);
  final menuShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(24),
    side: BorderSide(color: toneOutline.withValues(alpha: .52)),
  );
  return ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: toneBlue,
      brightness: light?Brightness.light:Brightness.dark,
      primary: light?dashboardNavy:dashboardGold,
      onPrimary: light?Colors.white:dashboardNavy,
      primaryContainer: tonePanelRaised,
      onPrimaryContainer: light?dashboardNavy:dashboardGold,
      secondary: toneBlue,
      onSecondary: dashboardNavy,
      secondaryContainer: tonePanelRaised,
      onSecondaryContainer: toneBlue,
      tertiary: toneSuccess,
      onTertiary: dashboardNavy,
      surface: tonePanel,
      onSurface: toneText,
      onSurfaceVariant: toneMuted,
      surfaceContainer: tonePanel,
      surfaceContainerHigh: tonePanelRaised,
      surfaceContainerHighest: tonePanelRaised,
      outline: toneOutline,
      outlineVariant: toneOutline,
      error: toneDanger,
      onError: dashboardNavy,
    ),
    scaffoldBackgroundColor: toneSand,
    fontFamilyFallback: const ['Montserrat', 'Cairo'],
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
          bodyColor: toneText,
          displayColor: toneText,
        ),
    appBarTheme: AppBarTheme(
      backgroundColor: light?Colors.white:dashboardNavy,
      foregroundColor: toneText,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleTextStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 20,
        fontWeight: FontWeight.w800,
        color: toneText,
      ),
    ),
    cardTheme: CardThemeData(
      color: tonePanel,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 6),
      shape: cardShape,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: tonePanelRaised,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      labelStyle: TextStyle(
        color: toneMuted,
        fontWeight: FontWeight.w600,
      ),
      hintStyle: TextStyle(color: toneMuted),
      prefixIconColor: toneBlue,
      suffixIconColor: toneMuted,
      border: fieldBorder,
      enabledBorder: fieldBorder,
      focusedBorder: focusBorder,
      errorBorder: fieldBorder.copyWith(
        borderSide: BorderSide(color: toneDanger),
      ),
      focusedErrorBorder: fieldBorder.copyWith(
        borderSide: BorderSide(color: toneDanger, width: 2),
      ),
      errorStyle: TextStyle(
        color: toneDanger,
        fontWeight: FontWeight.w700,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: dashboardGold,
        foregroundColor: dashboardNavy,
        disabledBackgroundColor: tonePanelRaised,
        disabledForegroundColor: toneMuted.withValues(alpha: .65),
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
        backgroundColor: tonePanelRaised,
        foregroundColor: toneText,
        side: BorderSide(color: toneControlOutline),
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        shape: actionShape,
        textStyle: actionText,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: toneBlue,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        shape: actionShape,
        textStyle: actionText,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: toneText,
        minimumSize: const Size(48, 48),
        shape: actionShape,
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: dashboardGold,
      foregroundColor: dashboardNavy,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: light?Colors.white:dashboardNavy,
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
              ? (light?dashboardNavy:dashboardGold)
              : toneMuted,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? dashboardNavy
              : toneMuted,
          size: 24,
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: light ? tonePanel : tonePanelRaised,
      shape: menuShape,
      surfaceTintColor: Colors.transparent,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      modalBarrierColor: dim,
      backgroundColor: tonePanel,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
    ),
    dialogTheme: DialogThemeData(
      barrierColor: dim,
      backgroundColor: light ? tonePanel : tonePanelRaised,
      surfaceTintColor: Colors.transparent,
      shape: menuShape,
      titleTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: toneText,
        fontSize: 22,
        fontWeight: FontWeight.w800,
      ),
      contentTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: toneText,
        fontSize: 15,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: tonePanelRaised,
      contentTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: toneText,
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
    ),
    dividerColor: toneOutline,
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: toneBlue,
    ),
    useMaterial3: true,
  );
}

/// Built-in dropdowns and popup menus use a transparent barrier. Leave
/// dismissal, focus and semantics to that barrier and tint underneath it.
class MenuDimObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PopupRoute || route.barrierColor != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final overlay = route.navigator?.overlay;
      if (overlay == null || !route.isActive || route.overlayEntries.isEmpty) {
        return;
      }
      final dim = OverlayEntry(
        builder: (context) => IgnorePointer(
          child: FadeTransition(
            opacity: route.animation!,
            child: ColoredBox(
              key: const ValueKey('menu-dim'),
              color: Theme.of(context).dialogTheme.barrierColor ?? Colors.black54,
            ),
          ),
        ),
      );
      overlay.insert(dim, below: route.overlayEntries.first);
      route.completed.whenComplete(() {
        if (overlay.mounted) dim.remove();
        dim.dispose();
      });
    });
  }
}
