import 'package:flutter/material.dart';
import 'app_tokens.dart';

class AppColors {
  // Canonical Light Civic Theme
  static const canvas = AppTokens.bgCanvas;
  static const surfaceLight = AppTokens.bgSurface;
  static const subtleLight = AppTokens.bgSubtle;
  static const ribbon = AppTokens.ribbonBg;
  static const ribbonBorder = AppTokens.ribbonBorder;

  // Dark Theme Surfaces
  static const background = Color(0xFF0B0F14);
  static const surface = Color(0xFF131924);
  static const cardDark = Color(0xFF161F2E);
  static const borderDark = Color(0xFF202735);
  static const borderLight = Color(0x28FFFFFF);
  
  // Standardized P1 Emergency Crimson
  static const accent = AppTokens.p1Fill;
  static const accentHover = AppTokens.p1Hover;
  static const tactileRed = AppTokens.p1Fill;
  static const emergencyRed = AppTokens.p1Fill;
  
  // Status & Accents
  static const volunteerEmerald = AppTokens.accHighBadge;
  static const routeBlue = Color(0xFF38BDF8);
  static const info = Color(0xFF38BDF8);
  static const infoSoft = Color(0x1F38BDF8);
  static const warningAmber = AppTokens.p3Fill;
  
  // Text Inks
  static const ink = Color(0xFFF0F6FC);
  static const inkDark = AppTokens.inkPrimary;
  static const secondary = Color(0xFFA1A1AA);
  static const secondaryDark = AppTokens.inkSecondary;
  static const line = Color(0x1FFFFFFF);
}

class AppTheme {
  static ThemeData light() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      fontFamily: 'Arial',
      fontFamilyFallback: AppTokens.fontStack,
      scaffoldBackgroundColor: AppTokens.bgCanvas,
      colorScheme: const ColorScheme.light(
        primary: AppTokens.p1Fill,
        secondary: AppTokens.accHighBadge,
        surface: AppTokens.bgSurface,
        error: AppTokens.p1Fill,
        onPrimary: Colors.white,
        onSurface: AppTokens.inkPrimary,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppTokens.ribbonBg,
        foregroundColor: AppTokens.ribbonText,
        elevation: 0,
        shape: Border(
          bottom: BorderSide(color: AppTokens.ribbonBorder, width: 1),
        ),
      ),
      cardTheme: CardThemeData(
        color: AppTokens.bgSurface,
        elevation: 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusCard),
          side: const BorderSide(color: AppTokens.borderSubtle),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppTokens.bgSurface,
        indicatorColor: AppTokens.ribbonBg,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const TextStyle(
              color: AppTokens.inkPrimary,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            );
          }
          return const TextStyle(
            color: AppTokens.inkSecondary,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          );
        }),
      ),
    );
  }

  static ThemeData dark() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      fontFamily: 'Arial',
      fontFamilyFallback: AppTokens.fontStack,
      scaffoldBackgroundColor: AppColors.background,
      colorScheme: const ColorScheme.dark(
        primary: AppColors.accent,
        secondary: AppColors.volunteerEmerald,
        surface: AppColors.surface,
        error: AppColors.emergencyRed,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.background,
        foregroundColor: AppColors.ink,
        elevation: 0,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppTokens.navyCanvasTop,
        indicatorColor: AppTokens.royalBlueAccent,
        elevation: 0,
        height: 64,
        iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
          color: states.contains(WidgetState.selected) ? Colors.white : const Color(0xFFC7D8F4),
          size: 22,
        )),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700);
          }
          return const TextStyle(color: Color(0xFFC7D8F4), fontSize: 11, fontWeight: FontWeight.w500);
        }),
      ),
    );
  }
}
