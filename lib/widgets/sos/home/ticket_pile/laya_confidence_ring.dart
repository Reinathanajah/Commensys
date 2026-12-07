import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Animated Admin Web CAD confidence ring: sweeps 0 -> confidence with red-orange-yellow-green-blue gradient.
class LayaConfidenceRing extends StatelessWidget {
  final double? confidence;
  final double size;

  const LayaConfidenceRing({super.key, required this.confidence, this.size = 96});

  @override
  Widget build(BuildContext context) {
    final clamped = confidence == null ? 0.0 : confidence!.clamp(0.0, 1.0);
    final score = confidence == null ? null : (clamped * 100).round();
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return Center(
      child: TweenAnimationBuilder<double>(
        key: ValueKey('ring_${score ?? 'none'}'),
        tween: Tween<double>(begin: 0.0, end: clamped),
        duration: disableAnim ? Duration.zero : const Duration(milliseconds: 900),
        curve: Curves.easeOutCubic,
        builder: (context, value, _) {
          final animatedScore = confidence == null ? '--' : '${(value * 100).round()}';
          return SizedBox(
            key: const Key('laya-confidence-ring'),
            width: size,
            height: size,
            child: CustomPaint(
              painter: _ConfidenceRingPainter(fraction: value),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      disableAnim ? (score?.toString() ?? '--') : animatedScore,
                      style: const TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        fontFamilyFallback: ['Plus Jakarta Sans', 'Arial', 'sans-serif'],
                        fontSize: 23,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.6,
                        color: Color(0xFF111827),
                        height: 1.0,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      '/100',
                      style: TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        fontFamilyFallback: ['Plus Jakarta Sans', 'Arial', 'sans-serif'],
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.4,
                        color: Color(0xFF475569),
                        height: 1.0,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ConfidenceRingPainter extends CustomPainter {
  final double fraction;
  const _ConfidenceRingPainter({required this.fraction});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final strokeW = size.shortestSide * 0.082;
    final radius = (size.shortestSide - strokeW) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = const Color(0xFFF1F5F9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeW,
    );

    if (fraction <= 0.001) return;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.round
      ..shader = const SweepGradient(
        startAngle: 0.0,
        endAngle: 2 * math.pi,
        colors: [
          Color(0xFFB42318), // Red
          Color(0xFFEA580C), // Orange
          Color(0xFFEAB308), // Yellow
          Color(0xFF16A34A), // Green
          Color(0xFF1D4ED8), // Blue
        ],
        stops: [0.04, 0.25, 0.50, 0.75, 0.96],
        transform: GradientRotation(-math.pi / 2),
      ).createShader(rect);

    canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * fraction.clamp(0.0, 1.0), false, paint);
  }

  @override
  bool shouldRepaint(covariant _ConfidenceRingPainter oldDelegate) => oldDelegate.fraction != fraction;
}
