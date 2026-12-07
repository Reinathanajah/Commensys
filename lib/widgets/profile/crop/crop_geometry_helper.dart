import 'dart:math' as math;
import 'package:flutter/material.dart';

enum CropDragKind { move, n, s, e, w, nw, ne, sw, se }

Rect defaultCropRectForStage({required Size stageSize, required bool lockSquare}) {
  if (!lockSquare || stageSize.width <= 0 || stageSize.height <= 0) {
    return const Rect.fromLTWH(0, 0, 1, 1);
  }
  final side = math.min(stageSize.width, stageSize.height);
  final nw = (side / stageSize.width).clamp(0.05, 1.0);
  final nh = (side / stageSize.height).clamp(0.05, 1.0);
  return Rect.fromLTWH((1.0 - nw) / 2, (1.0 - nh) / 2, nw, nh);
}

Rect computeNextCropRect({
  required Rect current,
  required CropDragKind kind,
  required Offset delta,
  required Size stageSize,
  required bool lockSquare,
}) {
  final sw = stageSize.width <= 0 ? 1.0 : stageSize.width;
  final sh = stageSize.height <= 0 ? 1.0 : stageSize.height;
  final minSide = math.max(1.0, math.min(sw, sh));
  final minPx = math.min(minSide, math.max(24.0, minSide * 0.16));

  var l = current.left * sw;
  var t = current.top * sh;
  var r = (current.left + current.width) * sw;
  var b = (current.top + current.height) * sh;

  if (kind == CropDragKind.move) {
    final w = r - l;
    final h = b - t;
    final nl = (l + delta.dx).clamp(0.0, math.max(0.0, sw - w));
    final nt = (t + delta.dy).clamp(0.0, math.max(0.0, sh - h));
    return Rect.fromLTWH(nl / sw, nt / sh, w / sw, h / sh);
  }

  if (lockSquare) {
    return _resizeLockedSquare(l, t, r, b, kind, delta, sw, sh, minPx);
  }

  if (kind == CropDragKind.w || kind == CropDragKind.nw || kind == CropDragKind.sw) {
    l = (l + delta.dx).clamp(0.0, r - minPx);
  }
  if (kind == CropDragKind.e || kind == CropDragKind.ne || kind == CropDragKind.se) {
    r = (r + delta.dx).clamp(l + minPx, sw);
  }
  if (kind == CropDragKind.n || kind == CropDragKind.nw || kind == CropDragKind.ne) {
    t = (t + delta.dy).clamp(0.0, b - minPx);
  }
  if (kind == CropDragKind.s || kind == CropDragKind.sw || kind == CropDragKind.se) {
    b = (b + delta.dy).clamp(t + minPx, sh);
  }
  return Rect.fromLTWH(l / sw, t / sh, (r - l) / sw, (b - t) / sh);
}

Rect _resizeLockedSquare(
  double l, double t, double r, double b,
  CropDragKind kind, Offset delta, double sw, double sh, double minPx,
) {
  final currSize = math.max(minPx, math.min(r - l, b - t));
  if (kind == CropDragKind.nw) {
    final maxS = math.min(r, b).clamp(minPx, math.min(sw, sh));
    final d = delta.dx.abs() >= delta.dy.abs() ? -delta.dx : -delta.dy;
    final s = (currSize + d).clamp(minPx, maxS);
    return Rect.fromLTWH((r - s) / sw, (b - s) / sh, s / sw, s / sh);
  }
  if (kind == CropDragKind.ne) {
    final maxS = math.min(sw - l, b).clamp(minPx, math.min(sw, sh));
    final d = delta.dx.abs() >= delta.dy.abs() ? delta.dx : -delta.dy;
    final s = (currSize + d).clamp(minPx, maxS);
    return Rect.fromLTWH(l / sw, (b - s) / sh, s / sw, s / sh);
  }
  if (kind == CropDragKind.sw) {
    final maxS = math.min(r, sh - t).clamp(minPx, math.min(sw, sh));
    final d = delta.dx.abs() >= delta.dy.abs() ? -delta.dx : delta.dy;
    final s = (currSize + d).clamp(minPx, maxS);
    return Rect.fromLTWH((r - s) / sw, t / sh, s / sw, s / sh);
  }
  if (kind == CropDragKind.se) {
    final maxS = math.min(sw - l, sh - t).clamp(minPx, math.min(sw, sh));
    final d = delta.dx.abs() >= delta.dy.abs() ? delta.dx : delta.dy;
    final s = (currSize + d).clamp(minPx, maxS);
    return Rect.fromLTWH(l / sw, t / sh, s / sw, s / sh);
  }
  final maxEdge = switch (kind) {
    CropDragKind.n => math.min(b, sw),
    CropDragKind.s => math.min(sh - t, sw),
    CropDragKind.w => math.min(r, sh),
    _ => math.min(sw - l, sh),
  };
  final edgeDelta = switch (kind) {
    CropDragKind.n => -delta.dy,
    CropDragKind.s => delta.dy,
    CropDragKind.w => -delta.dx,
    _ => delta.dx,
  };
  final s = (currSize + edgeDelta).clamp(minPx, math.max(minPx, maxEdge));
  final nl = switch (kind) {
    CropDragKind.w => r - s,
    CropDragKind.e => l,
    _ => ((l + r) / 2 - s / 2).clamp(0.0, math.max(0.0, sw - s)),
  };
  final nt = switch (kind) {
    CropDragKind.n => b - s,
    CropDragKind.s => t,
    _ => ((t + b) / 2 - s / 2).clamp(0.0, math.max(0.0, sh - s)),
  };
  return Rect.fromLTWH(nl / sw, nt / sh, s / sw, s / sh);
}
