import 'package:flutter/material.dart';

/// Builds the Picture 1 dual-chamber pinched connecting-pipe silhouette (borderless).
Path buildPinchedPipePath(Size size) {
  final w = size.width;
  final h = size.height;
  final r = (h * 0.22).clamp(10.0, 18.0);
  final pinchInsetY = h * 0.27;
  final leftShoulderX = w * 0.37;
  final rightShoulderX = w * 0.63;
  final midX = w * 0.50;

  return Path()
    ..moveTo(r, 0)
    ..lineTo(leftShoulderX, 0)
    ..cubicTo(w * 0.43, 0, w * 0.44, pinchInsetY, midX, pinchInsetY)
    ..cubicTo(w * 0.56, pinchInsetY, w * 0.57, 0, rightShoulderX, 0)
    ..lineTo(w - r, 0)
    ..quadraticBezierTo(w, 0, w, r)
    ..lineTo(w, h - r)
    ..quadraticBezierTo(w, h, w - r, h)
    ..lineTo(rightShoulderX, h)
    ..cubicTo(w * 0.57, h, w * 0.56, h - pinchInsetY, midX, h - pinchInsetY)
    ..cubicTo(w * 0.44, h - pinchInsetY, w * 0.43, h, leftShoulderX, h)
    ..lineTo(r, h)
    ..quadraticBezierTo(0, h, 0, h - r)
    ..lineTo(0, r)
    ..quadraticBezierTo(0, 0, r, 0)
    ..close();
}

class PinchedPipeClipper extends CustomClipper<Path> {
  const PinchedPipeClipper();

  @override
  Path getClip(Size size) => buildPinchedPipePath(size);

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

/// Paints the borderless heavy deep-navy pinched pipe surface with a subtle modern satin sheen.
class PinchedPipePainter extends CustomPainter {
  const PinchedPipePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final path = buildPinchedPipePath(size);
    final rect = Offset.zero & size;

    // Deep heavy navy ("biru dongker berat") without outer border.
    final basePaint = Paint()
      ..style = PaintingStyle.fill
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: [0.0, 0.5, 1.0],
        colors: [Color(0xFF061126), Color(0xFF0A1B3D), Color(0xFF0E2552)],
      ).createShader(rect);
    canvas.drawPath(path, basePaint);

    // Subtle matte diagonal highlight texture across the pinched chambers.
    final sheenPaint = Paint()
      ..style = PaintingStyle.fill
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: 0.08),
          Colors.white.withValues(alpha: 0.0),
          const Color(0xFF020916).withValues(alpha: 0.22),
        ],
      ).createShader(rect);
    canvas.drawPath(path, sheenPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
