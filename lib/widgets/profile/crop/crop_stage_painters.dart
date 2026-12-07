import 'package:flutter/material.dart';

import 'crop_geometry_helper.dart';

class KalceriaCropPainter extends CustomPainter {
  final Rect cropRect;
  final bool circularGuide;

  KalceriaCropPainter(this.cropRect, {required this.circularGuide});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(
      cropRect.left * size.width,
      cropRect.top * size.height,
      cropRect.width * size.width,
      cropRect.height * size.height,
    );
    final scrim = Paint()..color = const Color(0x99000000);
    if (rect.top > 0) canvas.drawRect(Rect.fromLTWH(0, 0, size.width, rect.top), scrim);
    if (rect.bottom < size.height) canvas.drawRect(Rect.fromLTWH(0, rect.bottom, size.width, size.height - rect.bottom), scrim);
    if (rect.left > 0) canvas.drawRect(Rect.fromLTWH(0, rect.top, rect.left, rect.height), scrim);
    if (rect.right < size.width) canvas.drawRect(Rect.fromLTWH(rect.right, rect.top, size.width - rect.right, rect.height), scrim);

    canvas.drawRect(rect, Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 1.5);
    final grid = Paint()..color = Colors.white.withValues(alpha: 0.4)..strokeWidth = 1;
    for (var i = 1; i <= 2; i++) {
      final dx = rect.left + rect.width * (i / 3);
      final dy = rect.top + rect.height * (i / 3);
      canvas.drawLine(Offset(dx, rect.top), Offset(dx, rect.bottom), grid);
      canvas.drawLine(Offset(rect.left, dy), Offset(rect.right, dy), grid);
    }
    if (circularGuide) {
      canvas.drawOval(rect.deflate(2), Paint()..color = Colors.white.withValues(alpha: 0.35)..style = PaintingStyle.stroke..strokeWidth = 1.1);
    }
  }

  @override
  bool shouldRepaint(covariant KalceriaCropPainter old) => old.cropRect != cropRect || old.circularGuide != circularGuide;
}

class CropCornerBracketPainter extends CustomPainter {
  final CropDragKind kind;

  CropCornerBracketPainter(this.kind);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 3.5..strokeCap = StrokeCap.round;
    const arm = 18.0;
    const pad = 8.0;
    final right = size.width - pad;
    final bottom = size.height - pad;
    final path = Path();
    if (kind == CropDragKind.nw) {
      path..moveTo(pad, pad + arm)..lineTo(pad, pad)..lineTo(pad + arm, pad);
    } else if (kind == CropDragKind.ne) {
      path..moveTo(right - arm, pad)..lineTo(right, pad)..lineTo(right, pad + arm);
    } else if (kind == CropDragKind.sw) {
      path..moveTo(pad, bottom - arm)..lineTo(pad, bottom)..lineTo(pad + arm, bottom);
    } else {
      path..moveTo(right - arm, bottom)..lineTo(right, bottom)..lineTo(right, bottom - arm);
    }
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(covariant CropCornerBracketPainter old) => old.kind != kind;
}
