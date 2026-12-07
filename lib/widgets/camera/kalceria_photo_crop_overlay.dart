import 'package:flutter/material.dart';

/// Kalceria-style 3x3 interactive photo crop grid overlay inside camera preview.
class KalceriaPhotoCropOverlay extends StatelessWidget {
  final Rect cropRect;
  final ValueChanged<Rect> onChanged;

  const KalceriaPhotoCropOverlay({super.key, required this.cropRect, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, box) {
        final w = box.maxWidth > 0 ? box.maxWidth : 1.0;
        final h = box.maxHeight > 0 ? box.maxHeight : 1.0;
        final left = cropRect.left * w;
        final top = cropRect.top * h;
        final rectW = cropRect.width * w;
        final rectH = cropRect.height * h;

        return Stack(
          children: [
            Positioned(top: 0, left: 0, right: 0, height: top, child: const ColoredBox(color: Color(0x8C000000))),
            Positioned(bottom: 0, left: 0, right: 0, top: top + rectH, child: const ColoredBox(color: Color(0x8C000000))),
            Positioned(top: top, height: rectH, left: 0, width: left, child: const ColoredBox(color: Color(0x8C000000))),
            Positioned(top: top, height: rectH, left: left + rectW, right: 0, child: const ColoredBox(color: Color(0x8C000000))),
            Positioned(
              left: left,
              top: top,
              width: rectW,
              height: rectH,
              child: GestureDetector(
                onPanUpdate: (d) {
                  final dx = d.delta.dx / w;
                  final dy = d.delta.dy / h;
                  final nl = (cropRect.left + dx).clamp(0.0, 1.0 - cropRect.width);
                  final nt = (cropRect.top + dy).clamp(0.0, 1.0 - cropRect.height);
                  onChanged(Rect.fromLTWH(nl, nt, cropRect.width, cropRect.height));
                },
                child: CustomPaint(
                  painter: _CropGridPainter(),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      _corner(Alignment.topLeft, (dx, dy) => _resize(dx / w, dy / h, leftEdge: true, topEdge: true)),
                      _corner(Alignment.topRight, (dx, dy) => _resize(dx / w, dy / h, rightEdge: true, topEdge: true)),
                      _corner(Alignment.bottomLeft, (dx, dy) => _resize(dx / w, dy / h, leftEdge: true, bottomEdge: true)),
                      _corner(Alignment.bottomRight, (dx, dy) => _resize(dx / w, dy / h, rightEdge: true, bottomEdge: true)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _resize(double dx, double dy, {bool leftEdge = false, bool topEdge = false, bool rightEdge = false, bool bottomEdge = false}) {
    const minSpan = 0.2;
    var l = cropRect.left, t = cropRect.top, r = cropRect.right, b = cropRect.bottom;
    if (leftEdge) l = (l + dx).clamp(0.0, r - minSpan);
    if (rightEdge) r = (r + dx).clamp(l + minSpan, 1.0);
    if (topEdge) t = (t + dy).clamp(0.0, b - minSpan);
    if (bottomEdge) b = (b + dy).clamp(t + minSpan, 1.0);
    onChanged(Rect.fromLTRB(l, t, r, b));
  }

  Widget _corner(Alignment align, void Function(double dx, double dy) onDrag) => Align(
    alignment: align,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (d) => onDrag(d.delta.dx, d.delta.dy),
      child: SizedBox(
        width: 32,
        height: 32,
        child: Center(
          child: Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(3), border: Border.all(color: Colors.black87, width: 1.2)),
          ),
        ),
      ),
    ),
  );
}

class _CropGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final border = Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 1.6;
    canvas.drawRect(Offset.zero & size, border);
    final grid = Paint()..color = const Color(0x70FFFFFF)..strokeWidth = 0.9;
    for (var i = 1; i <= 2; i++) {
      final x = size.width * i / 3;
      final y = size.height * i / 3;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
  }

  @override
  bool shouldRepaint(covariant _CropGridPainter oldDelegate) => false;
}
