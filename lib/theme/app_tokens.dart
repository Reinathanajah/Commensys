import 'package:flutter/material.dart';

/// Commensys Canonical Design Tokens for Flutter (Single Source of Truth)
/// Generated from tokens.json DTCG Specification
class AppTokens {
  // Canvas & Surfaces
  static const Color bgCanvas = Color(0xFFF5F5F2);
  static const Color bgSurface = Color(0xFFFFFFFF);
  static const Color bgSubtle = Color(0xFFEAF1F8);

  // Header CommandBar Ribbon
  static const Color ribbonBg = Color(0xFFA2C2E8);
  static const Color ribbonBorder = Color(0xFF84A7CE);
  static const Color ribbonText = Color(0xFF0F172A);

  // Commensys Navy-to-Sea-Blue Brand Canvas & 4.jpeg Ice Texture (DESIGN_EDGE / DESIGN_GLOBAL)
  static const List<String> fontStack = <String>[
    'Arial',
    'Helvetica',
    'Liberation Sans',
    'sans-serif',
  ];
  static const Color navyCanvasTop = Color(0xFF0A1938);
  static const Color navyCanvasMid = Color(0xFF0E295E);
  static const Color navyInputFill = Color(0xFF0E244D);
  static const Color seaCanvasBottom = Color(0xFF1458A8);
  static const Color royalBlueAccent = Color(0xFF1D4ED8);
  static const Color amberCta = Color(0xFFF59E0B);
  static const Color surfaceIceTint = Color(0xFFF4F8FF);
  static const Color badgeIceTint = Color(0xFFDBEAFE);
  static const Color cardBorderSoft = Color(0xFFBFDBFE);
  static const Color controlBorder = Color(0xFF587BA6);

  static const LinearGradient brandCanvasGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: [0.0, 0.52, 1.0],
    colors: [navyCanvasTop, navyCanvasMid, seaCanvasBottom],
  );

  // Ink & Typography
  static const Color inkPrimary = Color(0xFF202522);
  static const Color inkSecondary = Color(0xFF606963);
  static const Color inkSubtle = Color(0xFF94A3B8);

  // Borders
  static const Color borderSubtle = Color(0xFFE1E5E1);
  static const Color borderMedium = Color(0xFFCBD5E1);
  static const Color borderCard = Color(0xFF84A7CE);

  // Urgency Semantics (Accessible Contrast-Separated)
  static const Color p1Fill = Color(0xFFB42318);
  static const Color p1Hover = Color(0xFF911C13);
  static const Color p1Text = Color(0xFFB42318);

  static const Color p2Fill = Color(0xFFEA580C);
  static const Color p2Text = Color(0xFFC2410C);

  static const Color p3Fill = Color(0xFFCA8A04);
  static const Color p3Text = Color(0xFFA16207);

  static const Color p4Fill = Color(0xFF2563EB);
  static const Color p4Text = Color(0xFF1D4ED8);

  // Geospatial Accuracy
  static const Color accHighBadge = Color(0xFF16A34A);
  static const Color accHighText = Color(0xFF15803D);
  static const Color accDegBadge = Color(0xFFCA8A04);
  static const Color accDegText = Color(0xFFA16207);
  static const Color accCritBadge = Color(0xFFDC2626);
  static const Color accCritText = Color(0xFFB42318);

  // Actions
  static const Color actionPrimary = Color(0xFF0284C7);
  static const Color actionPrimaryHover = Color(0xFF0369A1);
  static const Color actionSuccess = Color(0xFF16A34A);

  // Radii
  static const double radiusChip = 6.0;
  static const double radiusCard = 10.0;
  static const double radiusModal = 16.0;
  static const double radiusPill = 9999.0;

  // Spacing (4pt grid)
  static const double spaceXs = 4.0;
  static const double spaceSm = 8.0;
  static const double spaceMd = 12.0;
  static const double spaceLg = 16.0;
  static const double spaceXl = 24.0;
  static const double space2Xl = 32.0;
  static const double space3Xl = 48.0;
}
