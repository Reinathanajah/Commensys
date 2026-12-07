import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';
import '../camera/kalceria_video_trimmer_bar.dart';

/// Read-only video progress scrubber with ONE draggable vertical pill handle, plain duration, and real mute/unmute toggle.
class EvidenceVideoControlBar extends StatelessWidget {
  final double positionSeconds, durationSeconds;
  final bool isMuted;
  final ValueChanged<double> onSeekToSeconds;
  final VoidCallback? onToggleMute;

  const EvidenceVideoControlBar({
    super.key,
    required this.positionSeconds,
    required this.durationSeconds,
    this.isMuted = false,
    required this.onSeekToSeconds,
    this.onToggleMute,
  });

  @override
  Widget build(BuildContext context) {
    final safeDur = durationSeconds > 0 ? durationSeconds : 1.0;
    final progress = (positionSeconds / safeDur).clamp(0.0, 1.0);
    final durationText = '${formatMediaDuration(positionSeconds)} / ${formatMediaDuration(durationSeconds)}';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (_, box) {
              final trackW = box.maxWidth > 0 ? box.maxWidth : 120.0;
              void seekAt(double localX) {
                final ratio = (localX / trackW).clamp(0.0, 1.0);
                onSeekToSeconds(ratio * safeDur);
              }
              final fillW = (progress * trackW).clamp(0.0, trackW).toDouble();
              const pillW = 6.0;
              final maxKnobLeft = trackW > pillW ? (trackW - pillW) : 0.0;
              final knobLeft = (fillW - (pillW / 2)).clamp(0.0, maxKnobLeft).toDouble();
              return Semantics(
                slider: true,
                label: 'Posisi pemutaran video',
                child: GestureDetector(
                  key: const Key('evidence_video_progress_track'),
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => seekAt(d.localPosition.dx),
                  onHorizontalDragStart: (d) => seekAt(d.localPosition.dx),
                  onHorizontalDragUpdate: (d) => seekAt(d.localPosition.dx),
                  child: SizedBox(
                    height: 40,
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        Container(
                          width: trackW,
                          height: 3.5,
                          decoration: BoxDecoration(
                            color: Colors.white38,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        if (fillW > 0)
                          Container(
                            key: const Key('evidence_video_progress_fill'),
                            width: fillW,
                            height: 3.5,
                            decoration: BoxDecoration(
                              color: AppTokens.royalBlueAccent,
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        Positioned(
                          left: knobLeft,
                          child: Container(
                            key: const Key('evidence_video_progress_knob'),
                            width: pillW,
                            height: 18,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(999),
                              boxShadow: const [
                                BoxShadow(color: Color(0x990A1120), blurRadius: 4, offset: Offset(0, 1)),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(width: 8),
        Text(
          durationText,
          key: const Key('evidence_video_duration_label'),
          style: const TextStyle(
            fontFamily: 'Arial',
            color: Colors.white,
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            fontFeatures: [FontFeature.tabularFigures()],
            shadows: [
              Shadow(color: Color(0xE60A1120), blurRadius: 3),
              Shadow(color: Color(0xE60A1120), offset: Offset(0, 1), blurRadius: 2),
            ],
          ),
        ),
        if (onToggleMute != null) ...[
          const SizedBox(width: 4),
          Semantics(
            button: true,
            label: isMuted ? 'Aktifkan suara video' : 'Bisukan suara video',
            child: IconButton(
              key: const Key('evidence_video_mute_btn'),
              onPressed: onToggleMute,
              tooltip: isMuted ? 'Suara Aktif' : 'Bisukan',
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              padding: EdgeInsets.zero,
              style: IconButton.styleFrom(backgroundColor: Colors.transparent),
              icon: Icon(
                isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                size: 21,
                color: Colors.white,
                shadows: const [
                  Shadow(color: Color(0xE60A1120), blurRadius: 3),
                  Shadow(color: Color(0xFF0A1120), offset: Offset(0, 1), blurRadius: 2),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
