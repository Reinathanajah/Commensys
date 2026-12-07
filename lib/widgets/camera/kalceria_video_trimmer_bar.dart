import 'package:flutter/material.dart';

String formatMediaDuration(double? totalSeconds) {
  final valid = (totalSeconds != null && totalSeconds.isFinite && totalSeconds >= 0) ? totalSeconds.floor() : 0;
  return '${(valid ~/ 60).toString().padLeft(2, '0')}:${(valid % 60).toString().padLeft(2, '0')}';
}

/// Frameless video duration trimmer bar with blue active track, borderless white circular handles, and plain white timestamp.
class KalceriaVideoTrimmerBar extends StatefulWidget {
  final double durationSeconds, trimStart, trimEnd;
  final int sizeBytes;
  final void Function(double startRatio, double endRatio, {String? activeHandle}) onTrimChanged;

  const KalceriaVideoTrimmerBar({
    super.key,
    required this.durationSeconds,
    required this.trimStart,
    required this.trimEnd,
    required this.sizeBytes,
    required this.onTrimChanged,
  });

  @override
  State<KalceriaVideoTrimmerBar> createState() => _KalceriaVideoTrimmerBarState();
}

class _KalceriaVideoTrimmerBarState extends State<KalceriaVideoTrimmerBar> {
  String? _activeHandle;

  void _drag(String handle, double dx, double width) {
    if (width <= 0) return;
    final ratioDelta = dx / width;
    if (handle == 'start') {
      widget.onTrimChanged((widget.trimStart + ratioDelta).clamp(0.0, (widget.trimEnd - 0.05).clamp(0.0, 0.95)), widget.trimEnd, activeHandle: 'start');
    } else {
      widget.onTrimChanged(widget.trimStart, (widget.trimEnd + ratioDelta).clamp((widget.trimStart + 0.05).clamp(0.05, 1.0), 1.0), activeHandle: 'end');
    }
  }

  @override
  Widget build(BuildContext context) {
    final safeDur = widget.durationSeconds > 0 ? widget.durationSeconds : 1.0;
    final showStart = _activeHandle == 'start' || (_activeHandle == null && widget.trimStart > 0.005);
    final badgeRatio = showStart ? widget.trimStart : widget.trimEnd;

    return LayoutBuilder(
      builder: (_, box) {
        final w = box.maxWidth > 0 ? box.maxWidth : 240.0;
        final maxBadgeLeft = w > 42 ? w - 42 : 0.0;
        final badgeLeft = (badgeRatio.clamp(0.08, 0.92) * w - 20).clamp(0.0, maxBadgeLeft);
        final maxHandleX = (w - 32) > -12.0 ? (w - 32) : -12.0;
        final startX = (widget.trimStart.clamp(0.0, 1.0) * w - 22).clamp(-12.0, maxHandleX);
        final endX = (widget.trimEnd.clamp(0.0, 1.0) * w - 22).clamp(-12.0, maxHandleX);

        return SizedBox(
          height: 36,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.bottomLeft,
            children: [
              Positioned(
                top: 0,
                left: badgeLeft,
                child: Text(
                  formatMediaDuration(badgeRatio * safeDur),
                  key: const Key('video_trim_time_badge'),
                  style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 12, fontWeight: FontWeight.w400),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 8,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: SizedBox(
                    height: 4,
                    width: w,
                    child: Stack(
                      children: [
                        Container(color: Colors.white24),
                        Positioned(
                          left: widget.trimStart * w,
                          width: ((widget.trimEnd - widget.trimStart) * w).clamp(2.0, w),
                          top: 0,
                          bottom: 0,
                          child: Container(color: const Color(0xFF3B82F6)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              _handle(const Key('video_trim_start_handle'), startX, _activeHandle == 'start', 'Awal trim', () => setState(() => _activeHandle = 'start'), () => setState(() => _activeHandle = null), (dx) => _drag('start', dx, w)),
              _handle(const Key('video_trim_end_handle'), endX, _activeHandle == 'end', 'Akhir trim', () => setState(() => _activeHandle = 'end'), () => setState(() => _activeHandle = null), (dx) => _drag('end', dx, w)),
            ],
          ),
        );
      },
    );
  }

  Widget _handle(Key key, double left, bool active, String label, VoidCallback onStart, VoidCallback onEnd, ValueChanged<double> onDelta) => Positioned(
    left: left,
    bottom: -12,
    height: 44,
    width: 44,
    child: Semantics(
      slider: true,
      label: label,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => onStart(),
        onHorizontalDragUpdate: (d) => onDelta(d.delta.dx),
        onHorizontalDragEnd: (_) => onEnd(),
        onHorizontalDragCancel: onEnd,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: active ? 18 : 14,
            height: active ? 18 : 14,
            decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
          ),
        ),
      ),
    ),
  );
}
