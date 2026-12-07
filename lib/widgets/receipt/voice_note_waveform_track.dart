import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../services/audio/voice_waveform_extractor.dart';

List<double> buildVoiceWaveformBars(String voiceId, {int count = 48, String? voiceUrl}) {
  final real = VoiceWaveformRegistry.instance.lookup(voiceId: voiceId, voiceUrl: voiceUrl, count: count);
  if (real != null && real.isNotEmpty) return real;
  var seed = 0;
  for (final code in voiceId.codeUnits) { seed = (seed * 31 + code) & 0x7fffffff; }
  return List<double>.generate(
    count,
    (i) => (4.5 + (math.sin((i + seed) * 0.62).abs() * 13.5) + ((i % 4) * 1.8)).clamp(4.0, 22.0),
  );
}

class VoiceWaveformBarsTrack extends StatelessWidget {
  final List<double> bars;
  final Color playedColor, unplayedColor;
  final ValueListenable<double> progressListenable;
  final bool isPlaying, canScrub;
  final void Function(TapUpDetails, double)? onTapUp;
  final void Function(DragDownDetails, double)? onDragDown;
  final void Function(DragStartDetails, double)? onDragStart;
  final void Function(DragUpdateDetails, double)? onDragUpdate;
  final VoidCallback? onDragCommit;

  const VoiceWaveformBarsTrack({
    super.key,
    required this.bars,
    required this.playedColor,
    required this.unplayedColor,
    required this.progressListenable,
    required this.isPlaying,
    required this.canScrub,
    this.onTapUp,
    this.onDragDown,
    this.onDragStart,
    this.onDragUpdate,
    this.onDragCommit,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (_, constraints) {
      final w = constraints.maxWidth;
      return MouseRegion(
        cursor: canScrub ? SystemMouseCursors.click : MouseCursor.defer,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: canScrub && onTapUp != null ? (d) => onTapUp!(d, w) : null,
          onHorizontalDragDown: canScrub && onDragDown != null ? (d) => onDragDown!(d, w) : null,
          onHorizontalDragStart: canScrub && onDragStart != null ? (d) => onDragStart!(d, w) : null,
          onHorizontalDragUpdate: canScrub && onDragUpdate != null ? (d) => onDragUpdate!(d, w) : null,
          onHorizontalDragEnd: canScrub ? (_) => onDragCommit?.call() : null,
          onHorizontalDragCancel: canScrub ? onDragCommit : null,
          child: SizedBox(
            height: 28,
            width: double.infinity,
            child: CustomPaint(
              painter: _InstagramBarsPainter(
                bars: bars,
                playedColor: playedColor,
                unplayedColor: unplayedColor,
                progressListenable: progressListenable,
                isPlaying: isPlaying,
              ),
            ),
          ),
        ),
      );
    });
  }
}

class _InstagramBarsPainter extends CustomPainter {
  final List<double> bars;
  final Color playedColor, unplayedColor;
  final ValueListenable<double> progressListenable;
  final bool isPlaying;

  _InstagramBarsPainter({
    required this.bars,
    required this.playedColor,
    required this.unplayedColor,
    required this.progressListenable,
    required this.isPlaying,
  }) : super(repaint: progressListenable);

  void _paintBars(Canvas canvas, Size size, int count, double barW, double step, Color color) {
    final paint = Paint()..color = color;
    final midY = size.height / 2;
    for (var i = 0; i < count; i++) {
      final srcIdx = ((i * bars.length) / count).floor().clamp(0, bars.length - 1);
      final h = bars[srcIdx].clamp(4.0, size.height);
      final x = i * step;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, midY - h / 2, barW, h), const Radius.circular(2)),
        paint,
      );
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty || size.width <= 0) return;
    const barW = 2.6;
    final count = (size.width / 5.0).floor().clamp(14, 60);
    final step = count > 1 ? (size.width - barW) / (count - 1) : 0.0;
    _paintBars(canvas, size, count, barW, step, unplayedColor);
    final ratio = progressListenable.value.clamp(0.0, 1.0);
    final clipRatio = ratio > 0 ? ratio : (isPlaying ? 0.02 : 0.0);
    if (clipRatio <= 0) return;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * clipRatio, size.height));
    _paintBars(canvas, size, count, barW, step, playedColor);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _InstagramBarsPainter old) =>
      old.isPlaying != isPlaying || old.playedColor != playedColor || old.unplayedColor != unplayedColor || old.bars != bars;
}
