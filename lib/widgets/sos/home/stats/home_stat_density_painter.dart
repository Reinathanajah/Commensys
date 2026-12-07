import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'home_stat_models.dart';

/// Paints vertical density axis line, horizontal black baseline, and growing grey-to-deep-blue event lines.
class HomeStatDensityPainter extends CustomPainter {
  final List<HomeDayIncidentStat> days;
  final int yMax;
  final double progress;
  final double topPad;

  const HomeStatDensityPainter({
    required this.days,
    required this.yMax,
    required this.progress,
    this.topPad = 6.0,
  });

  static Color densityTopColor(int count, int yMax) {
    final span = math.max(1, yMax - 1);
    final t = ((count - 1) / span).clamp(0.0, 1.0);
    if (t <= 0.45) {
      return Color.lerp(const Color(0xFF64748B), const Color(0xFF2563EB), t / 0.45)!;
    }
    return Color.lerp(const Color(0xFF2563EB), const Color(0xFF0A1938), (t - 0.45) / 0.55)!;
  }

  static Color densityBottomColor(int count, int yMax) {
    final t = ((count - 1) / math.max(1, yMax - 1)).clamp(0.0, 1.0);
    return Color.lerp(const Color(0xFF94A3B8), const Color(0xFF334155), t)!;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final baselineY = size.height - 0.5;
    final axisPaint = Paint()..color = Colors.black..strokeWidth = 1.0..style = PaintingStyle.stroke;
    canvas.drawLine(const Offset(0.5, 0), Offset(0.5, baselineY), axisPaint);
    canvas.drawLine(Offset(0.5, baselineY), Offset(size.width, baselineY), axisPaint);
    if (days.isEmpty || progress <= 0.0) return;

    const plotLeft = 2.0;
    final usableW = math.max(1.0, size.width - plotLeft);
    final usableH = math.max(1.0, baselineY - topPad);
    final slotW = usableW / days.length;
    final lineW = slotW.clamp(1.6, 2.5);
    final barPaint = Paint()..style = PaintingStyle.fill;

    for (var i = 0; i < days.length; i++) {
      final count = days[i].count;
      if (count <= 0) continue; // Zero events: intentionally draw no vertical line.
      final ratio = (count / yMax).clamp(0.0, 1.0);
      final targetH = math.max(4.5, ratio * usableH);
      final h = targetH * progress;
      if (h <= 0.2) continue;

      final cx = plotLeft + (i + 0.5) * slotW;
      final bottomY = baselineY - 0.5;
      final topY = bottomY - h;
      final rect = Rect.fromLTWH(cx - lineW / 2, topY, lineW, h);
      final topColor = densityTopColor(count, yMax);
      final bottomColor = densityBottomColor(count, yMax);
      barPaint.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [topColor, bottomColor],
      ).createShader(rect);
      canvas.drawRRect(RRect.fromRectAndCorners(rect, topLeft: const Radius.circular(1), topRight: const Radius.circular(1)), barPaint);
    }
  }

  @override
  bool shouldRepaint(covariant HomeStatDensityPainter old) =>
      old.progress != progress || old.yMax != yMax || old.days != days || old.topPad != topPad;
}
