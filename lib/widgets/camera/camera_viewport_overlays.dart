import 'package:flutter/material.dart';

import 'kalceria_photo_crop_overlay.dart';
import 'kalceria_video_trimmer_bar.dart';

/// Icon-only Photo / Video mode switch pill with white sliding background and blue active icon.
class CameraModeTogglePill extends StatelessWidget {
  final bool isVideoMode;
  final ValueChanged<bool> onModeToggle;

  const CameraModeTogglePill({super.key, required this.isVideoMode, required this.onModeToggle});

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final dur = disableAnim ? Duration.zero : const Duration(milliseconds: 180);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: const Color(0x66000000), borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _iconTab(
            key: const Key('camera_mode_photo_tab'),
            child: _PictureGlyph(color: !isVideoMode ? const Color(0xFF1D4ED8) : Colors.white70),
            label: 'Foto',
            active: !isVideoMode,
            duration: dur,
            onTap: () => onModeToggle(false),
          ),
          _iconTab(
            key: const Key('camera_mode_video_tab'),
            child: Icon(Icons.videocam_rounded, size: 20, color: isVideoMode ? const Color(0xFF1D4ED8) : Colors.white70),
            label: 'Video',
            active: isVideoMode,
            duration: dur,
            onTap: () => onModeToggle(true),
          ),
        ],
      ),
    );
  }

  Widget _iconTab({
    required Key key,
    required Widget child,
    required String label,
    required bool active,
    required Duration duration,
    required VoidCallback onTap,
  }) => Semantics(
    button: true,
    selected: active,
    label: label,
    child: Tooltip(
      message: label,
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: duration,
          curve: Curves.easeOutCubic,
          constraints: const BoxConstraints(minWidth: 44, minHeight: 34),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          decoration: BoxDecoration(
            color: active ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Center(child: child),
        ),
      ),
    ),
  );
}

class _PictureGlyph extends StatelessWidget {
  final Color color;
  const _PictureGlyph({required this.color});

  @override
  Widget build(BuildContext context) => SizedBox(
    key: const Key('camera_mode_photo_icon'),
    width: 20,
    height: 20,
    child: CustomPaint(painter: _PictureGlyphPainter(color)),
  );
}

class _PictureGlyphPainter extends CustomPainter {
  final Color color;
  const _PictureGlyphPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.1, h * 0.14, w * 0.8, h * 0.72), const Radius.circular(3.2)), stroke);
    canvas.drawCircle(Offset(w * 0.34, h * 0.36), w * 0.085, fill);
    final mountain = Path()
      ..moveTo(w * 0.16, h * 0.78)
      ..lineTo(w * 0.42, h * 0.50)
      ..lineTo(w * 0.58, h * 0.65)
      ..lineTo(w * 0.71, h * 0.52)
      ..lineTo(w * 0.84, h * 0.78)
      ..close();
    canvas.drawPath(mountain, fill);
  }

  @override
  bool shouldRepaint(covariant _PictureGlyphPainter old) => old.color != color;
}

/// Overlaid camera HUD: plain recording timer, brief guide prompt, animated media rotation, crop grid, & error box.
class CameraViewportOverlays extends StatelessWidget {
  final Widget? activeMedia;
  final String? inlineError;
  final bool hasPreview, isVideoPreview, isCropping, isRecording, isVideoMode, loading, showGuide, allowVideo;
  final double recordingSeconds;
  final double? previewAspectRatio;
  final int photoRotation, rotationTurns;
  final Rect cropRect;
  final ValueChanged<Rect> onCropChanged;
  final VoidCallback onRetry;

  const CameraViewportOverlays({
    super.key,
    required this.activeMedia,
    required this.inlineError,
    required this.hasPreview,
    required this.isVideoPreview,
    required this.isCropping,
    required this.isRecording,
    required this.isVideoMode,
    required this.loading,
    required this.showGuide,
    this.allowVideo = true,
    required this.recordingSeconds,
    required this.photoRotation,
    this.rotationTurns = 0,
    this.previewAspectRatio,
    required this.cropRect,
    required this.onCropChanged,
    required this.onRetry,
  });

  Widget? _buildPreviewStage(Duration rotDur, double turns) {
    if (activeMedia == null || (!hasPreview && inlineError != null)) return null;
    if (!hasPreview) return activeMedia!;
    final rotatedMedia = AnimatedRotation(turns: turns, duration: rotDur, curve: Curves.easeOutCubic, child: activeMedia!);
    final inner = Stack(
      fit: StackFit.expand,
      children: [
        rotatedMedia,
        if (!isVideoPreview && isCropping) KalceriaPhotoCropOverlay(cropRect: cropRect, onChanged: onCropChanged),
      ],
    );
    if (previewAspectRatio != null && previewAspectRatio! > 0) {
      return Center(child: AspectRatio(aspectRatio: previewAspectRatio!.clamp(0.25, 4.0), child: inner));
    }
    return inner;
  }

  Widget _buildRecordingTimer() => Positioned(
    top: 12,
    left: 0,
    right: 0,
    child: Center(
      child: Text(
        formatMediaDuration(recordingSeconds),
        key: const Key('camera_recording_timer_text'),
        style: const TextStyle(
          fontFamily: 'Arial',
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w400,
          letterSpacing: 0.6,
          shadows: [Shadow(color: Color(0x99000000), blurRadius: 8)],
        ),
      ),
    ),
  );

  Widget _buildGuidePrompt() => Center(
    child: IgnorePointer(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Text(
          allowVideo ? 'Ketuk untuk Foto atau tahan untuk Video' : 'Ketuk tombol kamera untuk mengambil foto',
          textAlign: TextAlign.center,
          style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 12.5, shadows: [Shadow(color: Colors.black, blurRadius: 6)]),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final rotDur = disableAnim ? Duration.zero : const Duration(milliseconds: 280);
    final turns = rotationTurns != 0 ? (rotationTurns * 0.25) : ((photoRotation ~/ 90) * 0.25);
    final previewStage = _buildPreviewStage(rotDur, turns);
    final showGuideText = !hasPreview && showGuide && !isRecording && !loading && inlineError == null;

    return Stack(
      fit: StackFit.expand,
      children: [
        if (previewStage != null) previewStage,
        if (isRecording) _buildRecordingTimer(),
        if (showGuideText) _buildGuidePrompt(),
        if (loading) const Center(child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5)),
        if (inlineError != null) _errorBox(),
      ],
    );
  }

  Widget _errorBox() => Center(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.videocam_off_rounded, color: Colors.white70, size: 36),
          const SizedBox(height: 10),
          Text(inlineError!, textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 13)),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: onRetry,
            style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white54), minimumSize: const Size(120, 44)),
            child: const Text('Coba Lagi', style: TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    ),
  );
}
