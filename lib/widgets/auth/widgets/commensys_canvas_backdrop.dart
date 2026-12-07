import 'package:flutter/material.dart';

import '../../../theme/app_tokens.dart';

/// Shared Commensys navy-to-sea-blue architectural contour backdrop with RepaintBoundary isolation.
class CommensysCanvasBackdrop extends StatelessWidget {
  final Widget child;

  const CommensysCanvasBackdrop({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        const Positioned.fill(
          child: RepaintBoundary(
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: AppTokens.brandCanvasGradient),
              child: CustomPaint(painter: _CanvasWavePainter()),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _CanvasWavePainter extends CustomPainter {
  const _CanvasWavePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final upperHorizon = Path()
      ..moveTo(0, size.height * 0.25)
      ..cubicTo(
        size.width * 0.28, size.height * 0.08,
        size.width * 0.68, size.height * 0.22,
        size.width, size.height * 0.14,
      )
      ..lineTo(size.width, 0)
      ..lineTo(0, 0)
      ..close();
    canvas.drawPath(
      upperHorizon,
      Paint()..color = AppTokens.navyCanvasTop.withValues(alpha: 0.48),
    );

    final midContour = Path()
      ..moveTo(0, size.height * 0.56)
      ..cubicTo(
        size.width * 0.34, size.height * 0.46,
        size.width * 0.66, size.height * 0.64,
        size.width, size.height * 0.52,
      );
    canvas.drawPath(
      midContour,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0xFF93C5FD).withValues(alpha: 0.12),
    );

    final crestSweep = Path()
      ..moveTo(0, size.height * 0.86)
      ..quadraticBezierTo(size.width * 0.54, size.height * 0.72, size.width, size.height * 0.81)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      crestSweep,
      Paint()..color = Colors.white.withValues(alpha: 0.055),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
