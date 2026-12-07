import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Frameless camera bottom controls (Viewfinder mode + Preview/Editor mode).
class KalceriaCameraControlsBar extends StatelessWidget {
  final bool hasPreview, isVideoPreview, isCropping, isVideoPlaying, isMuted;
  final bool isRecording, isVideoMode, canCapture, showMobileHardwareControls, canFlip, hasFlash, isFlashOn;
  final double recordingSeconds;
  final int zoomLevel, flipTurns;
  final VoidCallback onToggleZoom, onTakePhoto, onStartVideo, onStopVideo, onToggleFlash, onFlipCamera;
  final VoidCallback onRetake, onEditOrRotatePhoto, onTogglePlayPause, onToggleMute, onConfirm;

  const KalceriaCameraControlsBar({
    super.key,
    required this.hasPreview,
    required this.isVideoPreview,
    this.isCropping = false,
    this.isVideoPlaying = true,
    this.isMuted = false,
    required this.isRecording,
    this.isVideoMode = false,
    this.recordingSeconds = 0,
    this.zoomLevel = 1,
    this.canCapture = true,
    this.showMobileHardwareControls = false,
    this.canFlip = false,
    this.hasFlash = false,
    this.isFlashOn = false,
    this.flipTurns = 0,
    required this.onToggleZoom,
    required this.onTakePhoto,
    required this.onStartVideo,
    required this.onStopVideo,
    required this.onToggleFlash,
    required this.onFlipCamera,
    required this.onRetake,
    required this.onEditOrRotatePhoto,
    required this.onTogglePlayPause,
    required this.onToggleMute,
    required this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return SizedBox(
      height: hasPreview ? 52 : 66,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: hasPreview ? _previewRow() : _viewfinderRow(disableAnim),
      ),
    );
  }

  Widget _previewRow() => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      IconButton(
        key: const Key('camera_retake_btn'),
        onPressed: onRetake,
        tooltip: 'Ulangi',
        constraints: const BoxConstraints.tightFor(width: 44, height: 44),
        icon: Transform.flip(flipX: true, child: const Icon(Icons.refresh_rounded, size: 22, color: Colors.white)),
      ),
      IconButton(
        key: const Key('camera_confirm_btn'),
        onPressed: onConfirm,
        tooltip: 'Kirim Media',
        constraints: const BoxConstraints.tightFor(width: 44, height: 44),
        icon: const Icon(Icons.send_rounded, size: 26, color: Color(0xFF3B82F6)),
      ),
    ],
  );

  Widget _buildZoomControl(Duration zoomDur) => Align(
    alignment: Alignment.centerLeft,
    child: Semantics(
      button: true,
      label: 'Zoom kamera ${zoomLevel}x',
      child: InkWell(
        key: const Key('camera_zoom_btn'),
        onTap: onToggleZoom,
        borderRadius: BorderRadius.circular(22),
        child: SizedBox(
          width: 48,
          height: 44,
          child: Center(
            child: AnimatedScale(
              scale: zoomLevel >= 2 ? 1.28 : 1.0,
              duration: zoomDur,
              curve: Curves.easeOutBack,
              child: Text(
                '${zoomLevel}x',
                style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  VoidCallback? _resolveShutterTap() {
    if (!canCapture) return null;
    if (isRecording) return onStopVideo;
    return isVideoMode ? onStartVideo : onTakePhoto;
  }

  Widget _buildShutterButton(bool disableAnim) {
    final innerColor = (isRecording || isVideoMode) ? const Color(0xFFEF4444) : Colors.white;
    final label = isRecording ? 'Hentikan rekaman video' : (isVideoMode ? 'Rekam video' : 'Ambil foto atau tahan video');
    return Center(
      child: Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          key: const Key('web_camera_shutter_btn'),
          onTap: _resolveShutterTap(),
          onLongPressStart: !canCapture ? null : (_) { if (!isRecording) onStartVideo(); },
          onLongPressEnd: !canCapture ? null : (_) { if (isRecording) onStopVideo(); },
          child: SizedBox(
            width: 56,
            height: 56,
            child: CustomPaint(
              painter: _ShutterRingPainter(progress: isRecording ? (recordingSeconds / 60.0).clamp(0.0, 1.0) : 0.0, isRecording: isRecording),
              child: Center(
                child: AnimatedContainer(
                  key: const Key('camera_shutter_inner'),
                  duration: disableAnim ? Duration.zero : const Duration(milliseconds: 160),
                  width: isRecording ? 24 : 38,
                  height: isRecording ? 24 : 38,
                  decoration: BoxDecoration(color: innerColor, borderRadius: BorderRadius.circular(isRecording ? 6 : 99)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMobileHardwareControls(Duration flipDur) => Align(
    alignment: Alignment.centerRight,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasFlash)
          _iconBtn(const Key('camera_flash_btn'), Icons.flash_on_rounded, 'Flashlight', onToggleFlash, active: isFlashOn),
        if (canFlip)
          IconButton(
            key: const Key('web_camera_flip_btn'),
            onPressed: onFlipCamera,
            tooltip: 'Ganti Kamera',
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            icon: AnimatedRotation(
              turns: flipTurns * 0.5,
              duration: flipDur,
              curve: Curves.easeOutCubic,
              child: const Icon(Icons.flip_camera_android_rounded, size: 22, color: Colors.white),
            ),
          ),
      ],
    ),
  );

  Widget _viewfinderRow(bool disableAnim) {
    final zoomDur = disableAnim ? Duration.zero : const Duration(milliseconds: 200);
    final flipDur = disableAnim ? Duration.zero : const Duration(milliseconds: 360);
    return Stack(
      alignment: Alignment.center,
      children: [
        _buildZoomControl(zoomDur),
        _buildShutterButton(disableAnim),
        if (showMobileHardwareControls) _buildMobileHardwareControls(flipDur),
      ],
    );
  }

  Widget _iconBtn(Key key, IconData icon, String tooltip, VoidCallback? onTap, {bool active = false}) => IconButton(
    key: key,
    onPressed: onTap,
    tooltip: tooltip,
    constraints: const BoxConstraints.tightFor(width: 44, height: 44),
    icon: Icon(icon, size: 22, color: active ? const Color(0xFF3B82F6) : Colors.white),
  );
}

class _ShutterRingPainter extends CustomPainter {
  final double progress;
  final bool isRecording;
  const _ShutterRingPainter({required this.progress, required this.isRecording});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.shortestSide / 2) - 3;
    canvas.drawCircle(center, radius, Paint()..color = isRecording ? Colors.white24 : Colors.white..style = PaintingStyle.stroke..strokeWidth = 2.8);
    if (!isRecording) return;
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawArc(
      rect,
      -math.pi / 2,
      math.pi * 2 * progress.clamp(0.02, 1.0),
      false,
      Paint()
        ..color = const Color(0xFF3B82F6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override bool shouldRepaint(covariant _ShutterRingPainter old) => old.progress != progress || old.isRecording != isRecording;
}
