/// Three-layer warm-ivory + deep forest-teal ledger design system.
/// Anti-slop: zero violet/neon/glassmorphism; glare-safe WCAG AA contrast (>=4.5:1).
library;

import 'package:flutter/material.dart';

class ShopBillPrimitives {
  ShopBillPrimitives._();

  static const warmPaper = Color(0xFFF5F4EF);
  static const pureWhite = Color(0xFFFFFFFF);
  static const rowTint = Color(0xFFF9F8F5);
  static const stoneBorder = Color(0xFFDDD9CF);
  static const inkDark = Color(0xFF102320);
  static const slateMuted = Color(0xFF4A5A56);
  static const deepTeal = Color(0xFF0D4A42);
  static const deepTealHover = Color(0xFF155E54);
  static const mintActive = Color(0xFFB7EDE1);
  static const emerald700 = Color(0xFF0F6B4E);
  static const emerald800 = Color(0xFF0B523C);
  static const steel700 = Color(0xFF165A8A);
  static const terracotta700 = Color(0xFFC24B29);
  static const terracotta800 = Color(0xFFA63C1E);
  static const overdueBg = Color(0xFFFDF1EE);
  static const overdueInk = Color(0xFF9E2A2B);
  static const amber800 = Color(0xFF8F5100);
  static const amber50 = Color(0xFFFEF6E6);
}

class ShopBillColors {
  ShopBillColors._();

  // Semantic aliases consumed by widgets
  static const paper = ShopBillPrimitives.warmPaper;
  static const surface = ShopBillPrimitives.pureWhite;
  static const subtleRow = ShopBillPrimitives.rowTint;
  static const ledgerBorder = ShopBillPrimitives.stoneBorder;
  static const ink = ShopBillPrimitives.inkDark;
  static const muted = ShopBillPrimitives.slateMuted;
  static const sidebar = ShopBillPrimitives.deepTeal;
  static const sidebarActive = ShopBillPrimitives.mintActive;
  static const sidebarHover = ShopBillPrimitives.deepTealHover;
  static const sidebarText = Color(0xFFD6EAE6);
  static const sidebarMuted = Color(0xFFA9C9C3);
  static const primary = ShopBillPrimitives.emerald700;
  static const primaryPressed = ShopBillPrimitives.emerald800;
  static const secondary = ShopBillPrimitives.steel700;
  static const cta = ShopBillPrimitives.terracotta700;
  static const ctaPressed = ShopBillPrimitives.terracotta800;
  static const warningInk = ShopBillPrimitives.amber800;
  static const warningBg = ShopBillPrimitives.amber50;
  static const dangerInk = ShopBillPrimitives.overdueInk;
  static const dangerBg = ShopBillPrimitives.overdueBg;
}

class ShopBillSpace {
  ShopBillSpace._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double radiusSm = 8;
  static const double radiusMd = 12;
  static const double touchMin = 44;
}

const TextStyle tabularNumberStyle = TextStyle(
  fontFeatures: [FontFeature.tabularFigures()],
);

ThemeData buildShopBillTheme() {
  const colorScheme = ColorScheme(
    brightness: Brightness.light,
    primary: ShopBillColors.primary,
    onPrimary: Colors.white,
    secondary: ShopBillColors.secondary,
    onSecondary: Colors.white,
    error: ShopBillColors.dangerInk,
    onError: Colors.white,
    surface: ShopBillColors.surface,
    onSurface: ShopBillColors.ink,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: ShopBillColors.paper,
    dividerColor: ShopBillColors.ledgerBorder,
    focusColor: ShopBillColors.primary.withValues(alpha: 0.14),
    cardTheme: const CardThemeData(
      color: ShopBillColors.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(ShopBillSpace.radiusMd)),
        side: BorderSide(color: ShopBillColors.ledgerBorder),
      ),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: ShopBillColors.surface,
      isDense: true,
      contentPadding: EdgeInsets.symmetric(
        horizontal: ShopBillSpace.md,
        vertical: ShopBillSpace.md,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(ShopBillSpace.radiusSm)),
        borderSide: BorderSide(color: ShopBillColors.ledgerBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(ShopBillSpace.radiusSm)),
        borderSide: BorderSide(color: ShopBillColors.ledgerBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(ShopBillSpace.radiusSm)),
        borderSide: BorderSide(color: ShopBillColors.primary, width: 2),
      ),
      labelStyle: TextStyle(color: ShopBillColors.muted, fontSize: 13),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(ShopBillSpace.touchMin, ShopBillSpace.touchMin),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style:
          FilledButton.styleFrom(
            backgroundColor: ShopBillColors.primary,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 46),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(
                Radius.circular(ShopBillSpace.radiusSm),
              ),
            ),
            textStyle: const TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ).copyWith(
            backgroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.pressed)) {
                return ShopBillColors.primaryPressed;
              }
              if (states.contains(WidgetState.disabled)) {
                return ShopBillColors.ledgerBorder;
              }
              return ShopBillColors.primary;
            }),
          ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ShopBillColors.ink,
        minimumSize: const Size(0, 46),
        side: const BorderSide(color: ShopBillColors.ledgerBorder),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(
            Radius.circular(ShopBillSpace.radiusSm),
          ),
        ),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      ),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: ShopBillColors.surface,
      foregroundColor: ShopBillColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: Border(bottom: BorderSide(color: ShopBillColors.ledgerBorder)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: ShopBillColors.surface,
      indicatorColor: ShopBillColors.sidebarActive,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      labelTextStyle: WidgetStateProperty.all(
        const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
    ),
    textTheme: const TextTheme(
      headlineSmall: TextStyle(
        color: ShopBillColors.ink,
        fontSize: 22,
        fontWeight: FontWeight.w700,
      ),
      titleMedium: TextStyle(
        color: ShopBillColors.ink,
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
      bodyMedium: TextStyle(color: ShopBillColors.ink, fontSize: 14),
      bodySmall: TextStyle(color: ShopBillColors.muted, fontSize: 12),
    ),
  );
}
