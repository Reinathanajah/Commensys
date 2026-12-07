import 'package:flutter/material.dart';

/// Semantic ambient aurora wash variants for white card surfaces.
enum AuroraSurfaceTone { cyan, rose }

class AuroraTonePalette {
  final Color defaultBorder;
  final List<Color> baseGradient;
  final List<Color> topRightOrb;
  final List<Color> bottomLeftOrb;
  final List<Color> centerOrb;

  const AuroraTonePalette({
    required this.defaultBorder,
    required this.baseGradient,
    required this.topRightOrb,
    required this.bottomLeftOrb,
    required this.centerOrb,
  });
}

const AuroraTonePalette _cyanPalette = AuroraTonePalette(
  defaultBorder: Color(0xFF93DDFF),
  baseGradient: [Color(0xFFFFFFFF), Color(0xFFECF9FF), Color(0xFFD6F2FF)],
  topRightOrb: [Color(0xC29CE8FF), Color(0x52BAE6FD), Color(0x00FFFFFF)],
  bottomLeftOrb: [Color(0xB8A5F3FC), Color(0x4A7DD3FC), Color(0x00FFFFFF)],
  centerOrb: [Color(0x7DCCF4FF), Color(0x00FFFFFF)],
);

const AuroraTonePalette _rosePalette = AuroraTonePalette(
  defaultBorder: Color(0xFFFDA4AF),
  baseGradient: [Color(0xFFFFFFFF), Color(0xFFFFF4F6), Color(0xFFFFE4E8)],
  topRightOrb: [Color(0xC2FECDD3), Color(0x52FDA4AF), Color(0x00FFFFFF)],
  bottomLeftOrb: [Color(0xB8FFD6E0), Color(0x4AFECDD3), Color(0x00FFFFFF)],
  centerOrb: [Color(0x80FFE4E8), Color(0x00FFFFFF)],
);

AuroraTonePalette auroraTonePaletteFor(AuroraSurfaceTone tone) =>
    tone == AuroraSurfaceTone.rose ? _rosePalette : _cyanPalette;
