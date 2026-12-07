import 'package:flutter/material.dart';

/// Rounded container painted with a subtle dashed border.
class HomeDashedBox extends StatelessWidget {
  final Widget child;
  final Color borderColor;
  final Color? fillColor;
  final double radius;
  final double strokeWidth;
  final EdgeInsetsGeometry? padding;

  const HomeDashedBox({
    super.key,
    required this.child,
    this.borderColor = const Color(0xFF94A3B8),
    this.fillColor,
    this.radius = 16,
    this.strokeWidth = 1.5,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final content = padding == null ? child : Padding(padding: padding!, child: child);
    return CustomPaint(
      painter: _DashedRRectPainter(color: borderColor, radius: radius, strokeWidth: strokeWidth, fillColor: fillColor),
      child: content,
    );
  }
}

class _DashedRRectPainter extends CustomPainter {
  final Color color;
  final Color? fillColor;
  final double radius, strokeWidth;

  const _DashedRRectPainter({
    required this.color,
    required this.radius,
    required this.strokeWidth,
    this.fillColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    if (fillColor != null) {
      canvas.drawRRect(rect, Paint()..color = fillColor!);
    }
    final path = Path()..addRRect(rect);
    final paint = Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = strokeWidth;
    const dash = 7.0, gap = 5.0;
    for (final metric in path.computeMetrics()) {
      double dist = 0.0;
      while (dist < metric.length) {
        canvas.drawPath(metric.extractPath(dist, (dist + dash).clamp(0.0, metric.length)), paint);
        dist += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter old) =>
      old.color != color || old.fillColor != fillColor || old.radius != radius || old.strokeWidth != strokeWidth;
}
