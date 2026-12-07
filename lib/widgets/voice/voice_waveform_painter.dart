import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Renders either the real-time signed microphone PCM oscilloscope trace (on Web Audio)
/// or a continuous symmetric amplitude envelope (on scalar-dB platforms).
class NavyRollingWavePainter extends CustomPainter {
  final List<double> samples;
  final List<double>? pcmTrace;
  final List<double>? Function()? pcmTraceProvider;
  final bool isActive;
  final double Function() phaseShift;
  final Color navyColor;

  NavyRollingWavePainter({
    required this.samples,
    this.pcmTrace,
    this.pcmTraceProvider,
    required this.isActive,
    required this.phaseShift,
    required this.navyColor,
    super.repaint,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final trace = pcmTrace ?? pcmTraceProvider?.call();
    if (trace != null && trace.length >= 2) {
      _paintLivePcmTrace(canvas, size, trace);
      return;
    }
    _paintAmplitudeEnvelope(canvas, size);
  }

  void _paintLivePcmTrace(Canvas canvas, Size size, List<double> trace) {
    final count = trace.length;
    final midY = size.height / 2.0;
    final stepX = size.width / (count - 1);
    final activeScale = isActive ? 1.0 : 0.35;
    final maxDisp = size.height * 0.44;

    final pts = <Offset>[];
    for (var i = 0; i < count; i++) {
      final edgeTaper = (math.min(i, count - 1 - i) / 4.0).clamp(0.0, 1.0);
      final raw = trace[i].isFinite ? trace[i].clamp(-1.0, 1.0) : 0.0;
      final dy = raw * maxDisp * edgeTaper * activeScale;
      pts.add(Offset(i * stepX, (midY + dy).clamp(2.0, size.height - 2.0)));
    }

    final linePath = _buildSmoothPath(pts);
    canvas.drawPath(
      linePath,
      Paint()
        ..color = isActive ? navyColor : navyColor.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void _paintAmplitudeEnvelope(Canvas canvas, Size size) {
    final count = samples.length;
    if (count < 2) return;
    final midY = size.height / 2.0;
    final stepX = size.width / (count - 1);
    final rawShift = phaseShift();
    final subPixel = (rawShift - rawShift.floor()).clamp(0.0, 1.0);
    final activeScale = isActive ? 1.0 : 0.35;
    final maxHalf = size.height * 0.44;

    final upper = <Offset>[];
    final lower = <Offset>[];
    var maxNorm = 0.0;

    for (var i = 0; i < count; i++) {
      final amp = samples[i].clamp(0.05, 1.0);
      final norm = ((amp - 0.05) / 0.95).clamp(0.0, 1.0);
      if (norm > maxNorm) maxNorm = norm;
      final x = (i * stepX - subPixel * stepX * 0.45).clamp(0.0, size.width);
      final edgeTaper = (math.min(i, count - 1 - i) / 4.0).clamp(0.18, 1.0);
      final halfH = norm <= 0.012 ? 0.0 : maxHalf * norm * edgeTaper * activeScale;
      upper.add(Offset(x, (midY - halfH).clamp(2.0, size.height - 2.0)));
      lower.add(Offset(x, (midY + halfH).clamp(2.0, size.height - 2.0)));
    }

    final strokeColor = isActive ? navyColor : navyColor.withValues(alpha: 0.45);
    if (maxNorm <= 0.012) {
      canvas.drawLine(
        Offset(0, midY),
        Offset(size.width, midY),
        Paint()
          ..color = strokeColor
          ..strokeWidth = 3.2
          ..strokeCap = StrokeCap.round,
      );
      return;
    }

    final fillPath = _buildSmoothPath(upper);
    for (var i = lower.length - 1; i >= 0; i--) {
      fillPath.lineTo(lower[i].dx, lower[i].dy);
    }
    fillPath.close();

    canvas.drawPath(
      fillPath,
      Paint()
        ..color = navyColor.withValues(alpha: isActive ? 0.16 : 0.08)
        ..style = PaintingStyle.fill,
    );

    final contourPaint = Paint()
      ..color = strokeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(_buildSmoothPath(upper), contourPaint);
    canvas.drawPath(_buildSmoothPath(lower), contourPaint);
  }

  Path _buildSmoothPath(List<Offset> pts) {
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      final prev = pts[i - 1];
      final curr = pts[i];
      path.quadraticBezierTo(prev.dx, prev.dy, (prev.dx + curr.dx) / 2.0, (prev.dy + curr.dy) / 2.0);
    }
    path.lineTo(pts.last.dx, pts.last.dy);
    return path;
  }

  @override
  bool shouldRepaint(covariant NavyRollingWavePainter old) =>
      old.isActive != isActive || old.pcmTrace != pcmTrace;
}
