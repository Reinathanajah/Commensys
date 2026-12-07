import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Paints a 3-plane fluid aperture reveal expanding from pure white (#FFFFFF)
/// into the Commensys deep midnight-to-sea-blue canvas gradient.
class AuthIntroSplashPainter extends CustomPainter {
  static final Paint _whitePaint = Paint()..color = Colors.white;
  final double progress;
  final ui.FragmentProgram? shaderProgram;

  const AuthIntroSplashPainter({
    required this.progress,
    this.shaderProgram,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.clamp(0.0, 1.0);
    if (t <= 0.001) {
      canvas.drawRect(Offset.zero & size, _whitePaint);
      return;
    }

    final program = shaderProgram;
    if (program != null) {
      final shader = program.fragmentShader()
        ..setFloat(0, size.width)
        ..setFloat(1, size.height)
        ..setFloat(2, t);
      canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
      return;
    }

    _paintFallbackSplash(canvas, size, t);
  }

  void _paintFallbackSplash(Canvas canvas, Size size, double t) {
    final rect = Offset.zero & size;
    final inkShader = AppTokens.brandCanvasGradient.createShader(rect);
    final eased = const Cubic(0.22, 1.0, 0.36, 1.0).transform(t);
    if (eased >= 0.999) {
      canvas.drawRect(rect, Paint()..shader = inkShader);
      return;
    }
    canvas.drawRect(rect, _whitePaint);

    final maxDiag = math.sqrt(size.width * size.width + size.height * size.height);
    final center = Offset(size.width * 0.5, size.height * 0.46);

    final outerCrest = _fluidWavePath(center, maxDiag * 0.88 * eased, eased, phase: 0.9);
    canvas.drawPath(
      outerCrest,
      Paint()..color = AppTokens.royalBlueAccent.withValues(alpha: (0.28 * (1.0 - eased * 0.5)).clamp(0.0, 0.28)),
    );

    final midWave = _fluidWavePath(center, maxDiag * 0.82 * eased, eased, phase: -0.6);
    canvas.drawPath(
      midWave,
      Paint()..color = AppTokens.seaCanvasBottom.withValues(alpha: 0.65),
    );

    final corePath = _fluidWavePath(center, maxDiag * 0.77 * eased, eased, phase: 0.0);
    canvas.drawPath(corePath, Paint()..shader = inkShader);

    if (eased < 0.88) {
      _paintMicroCaustics(canvas, center, maxDiag, eased, inkShader);
      _paintSpecularRim(canvas, corePath, eased);
    }

    if (eased > 0.80) {
      final settleAlpha = ((eased - 0.80) / 0.20).clamp(0.0, 1.0);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = inkShader
          ..color = Colors.white.withValues(alpha: settleAlpha),
      );
    }
  }

  Path _fluidWavePath(Offset center, double baseRadius, double t, {required double phase}) {
    const segments = 32;
    final path = Path();
    for (var i = 0; i <= segments; i++) {
      final angle = (i / segments) * math.pi * 2;
      final harmonic = 0.84 +
          0.14 * math.sin(angle * 3.0 + t * 2.8 + phase) +
          0.08 * math.cos(angle * 5.0 - t * 3.4 - phase);
      final r = baseRadius * harmonic;
      final pt = Offset(
        center.dx + math.cos(angle) * r,
        center.dy + math.sin(angle) * r * 1.05,
      );
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    return path..close();
  }

  void _paintMicroCaustics(Canvas canvas, Offset center, double maxDiag, double t, Shader shader) {
    const vectors = [
      Offset(-0.26, -0.30),
      Offset(0.29, -0.24),
      Offset(-0.30, 0.24),
      Offset(0.26, 0.29),
    ];
    for (var i = 0; i < vectors.length; i++) {
      final drift = maxDiag * (0.15 + 0.33 * t);
      final pos = center + vectors[i] * drift;
      final r = maxDiag * (0.038 + 0.10 * t) * (1.0 - i * 0.12);
      canvas.drawCircle(pos, r, Paint()..shader = shader);
    }
  }

  void _paintSpecularRim(Canvas canvas, Path corePath, double t) {
    final rimAlpha = (0.46 * (1.0 - t)).clamp(0.0, 0.46);
    canvas.drawPath(
      corePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2 * (1.0 - t * 0.45)
        ..color = const Color(0xFF93C5FD).withValues(alpha: rimAlpha),
    );
  }

  @override
  bool shouldRepaint(covariant AuthIntroSplashPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.shaderProgram != shaderProgram;
  }
}
