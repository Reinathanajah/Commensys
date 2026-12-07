import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Paints dual-hemisphere pulsing echo arcs behind the idle swipe handle (top blue, bottom red).
class DualHemisphereEchoPainter extends CustomPainter {
  final double progress;
  final Color topColor;
  final Color bottomColor;

  const DualHemisphereEchoPainter({
    required this.progress,
    required this.topColor,
    required this.bottomColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    for (final shift in const [0.0, 0.48]) {
      final t = (progress + shift) % 1.0;
      final radius = 33.0 + (26.0 * Curves.easeOut.transform(t));
      final alpha = (1.0 - t).clamp(0.0, 1.0) * 0.65;
      if (alpha <= 0.01) continue;
      final rect = Rect.fromCircle(center: center, radius: radius);

      final topPaint = Paint()
        ..color = topColor.withValues(alpha: alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2 - (1.4 * t)
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(rect, math.pi + 0.14, math.pi - 0.28, false, topPaint);

      final bottomPaint = Paint()
        ..color = bottomColor.withValues(alpha: alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2 - (1.4 * t)
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(rect, 0.14, math.pi - 0.28, false, bottomPaint);
    }
  }

  @override
  bool shouldRepaint(covariant DualHemisphereEchoPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

/// Animated flowing dashed-chevron arrow cues pointing up (accept) or down (decline).
class DashedArrowTrail extends StatelessWidget {
  final bool pointingUp;
  final double phase;
  final Color accent;
  final double emphasis;

  const DashedArrowTrail({
    super.key,
    required this.pointingUp,
    required this.phase,
    required this.accent,
    required this.emphasis,
  });

  @override
  Widget build(BuildContext context) {
    final indices = pointingUp ? const [2, 1, 0] : const [0, 1, 2];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final step in indices)
          Builder(
            builder: (_) {
              final wave = (phase * 3.0 - step * 0.55) % 1.0;
              final baseAlpha = 0.24 + (0.68 * (1.0 - (wave - 0.5).abs() * 2.0).clamp(0.0, 1.0));
              final alpha = (baseAlpha + emphasis * 0.35).clamp(0.2, 1.0);
              final color = Color.lerp(Colors.white, accent, 0.32 + emphasis * 0.55)!.withValues(alpha: alpha);
              return Transform.translate(
                offset: Offset(0, (pointingUp ? -1 : 1) * wave * 2.5),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 1.5),
                  child: CustomPaint(
                    size: const Size(22, 10),
                    painter: _DashedChevronPainter(pointingUp: pointingUp, color: color),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

class _DashedChevronPainter extends CustomPainter {
  final bool pointingUp;
  final Color color;

  const _DashedChevronPainter({required this.pointingUp, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.32)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;

    final midX = size.width / 2;
    final tipY = pointingUp ? 1.5 : size.height - 1.5;
    final wingY = pointingUp ? size.height - 1.5 : 1.5;

    final leftPath = Path()
      ..moveTo(2, wingY)
      ..lineTo(midX - 2.2, tipY + (pointingUp ? 1.0 : -1.0));
    final rightPath = Path()
      ..moveTo(size.width - 2, wingY)
      ..lineTo(midX + 2.2, tipY + (pointingUp ? 1.0 : -1.0));

    canvas.drawPath(leftPath, shadowPaint);
    canvas.drawPath(rightPath, shadowPaint);
    canvas.drawPath(leftPath, paint);
    canvas.drawPath(rightPath, paint);
  }

  @override
  bool shouldRepaint(covariant _DashedChevronPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.pointingUp != pointingUp;
}
