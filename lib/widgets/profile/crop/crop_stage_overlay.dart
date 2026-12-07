import 'package:flutter/material.dart';

import 'crop_geometry_helper.dart';
import 'crop_stage_painters.dart';

class CropStageOverlay extends StatelessWidget {
  final Rect cropRect;
  final bool lockSquare;
  final bool circularGuide;
  final ValueChanged<Rect> onCropChanged;

  const CropStageOverlay({
    super.key,
    required this.cropRect,
    required this.onCropChanged,
    this.lockSquare = true,
    this.circularGuide = true,
  });

  void _drag(DragUpdateDetails d, Size stage, CropDragKind kind) {
    onCropChanged(computeNextCropRect(
      current: cropRect,
      kind: kind,
      delta: d.delta,
      stageSize: stage,
      lockSquare: lockSquare,
    ));
  }

  Widget _corner(Size stage, CropDragKind kind) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (d) => _drag(d, stage, kind),
      child: SizedBox(width: 44, height: 44, child: CustomPaint(painter: CropCornerBracketPainter(kind))),
    );
  }

  Widget _edge(Size stage, CropDragKind kind, {required bool horizontal}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (d) => _drag(d, stage, kind),
      child: Container(
        width: horizontal ? 44 : 28,
        height: horizontal ? 28 : 44,
        alignment: Alignment.center,
        child: Container(
          width: horizontal ? 28 : 3.5,
          height: horizontal ? 3.5 : 28,
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(2)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final left = cropRect.left * size.width;
        final top = cropRect.top * size.height;
        final boxW = cropRect.width * size.width;
        final boxH = cropRect.height * size.height;

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: IgnorePointer(child: CustomPaint(painter: KalceriaCropPainter(cropRect, circularGuide: circularGuide))),
            ),
            Positioned(
              left: left,
              top: top,
              width: boxW,
              height: boxH,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanUpdate: (d) => _drag(d, size, CropDragKind.move),
                child: const SizedBox.expand(),
              ),
            ),
            Positioned(left: left + boxW / 2 - 22, top: top - 14, child: _edge(size, CropDragKind.n, horizontal: true)),
            Positioned(left: left + boxW / 2 - 22, top: top + boxH - 14, child: _edge(size, CropDragKind.s, horizontal: true)),
            Positioned(left: left - 14, top: top + boxH / 2 - 22, child: _edge(size, CropDragKind.w, horizontal: false)),
            Positioned(left: left + boxW - 14, top: top + boxH / 2 - 22, child: _edge(size, CropDragKind.e, horizontal: false)),
            Positioned(left: left - 8, top: top - 8, child: _corner(size, CropDragKind.nw)),
            Positioned(left: left + boxW - 36, top: top - 8, child: _corner(size, CropDragKind.ne)),
            Positioned(left: left - 8, top: top + boxH - 36, child: _corner(size, CropDragKind.sw)),
            Positioned(left: left + boxW - 36, top: top + boxH - 36, child: _corner(size, CropDragKind.se)),
          ],
        );
      },
    );
  }
}
