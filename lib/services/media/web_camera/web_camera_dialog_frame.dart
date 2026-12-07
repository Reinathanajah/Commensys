import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../widgets/camera/camera_viewport_overlays.dart';
import '../../../widgets/camera/kalceria_camera_controls_bar.dart';
import '../../../widgets/receipt/evidence_video_control_bar.dart';

/// Frameless camera capture & read-only preview dialog adapting smoothly between portrait and landscape screens.
class WebCameraDialogFrame extends StatefulWidget {
  final Widget? videoView, previewView;
  final String? inlineError;
  final bool hasPreview, isVideoPreview, isCropping, isVideoPlaying, isMuted, isRecordingMuted;
  final bool isRecording, isVideoMode, canCapture, showMobileHardwareControls, canFlip, hasFlash, isFlashOn, loading, showGuide, allowVideo;
  final double recordingSeconds, videoDurationSeconds, videoPositionSeconds, trimStart, trimEnd;
  final double? previewAspectRatio, liveAspectRatio;
  final int zoomLevel, photoRotation, rotationTurns, flipTurns, previewByteLength;
  final Rect cropRect;
  final Duration centerControlsDimDelay;
  final ValueChanged<Rect> onCropChanged;
  final void Function(double s, double e, {String? activeHandle}) onTrimChanged;
  final ValueChanged<double>? onSeekVideo;
  final ValueChanged<bool> onModeToggle;
  final VoidCallback onClose, onToggleZoom, onTakePhoto, onStartVideo, onStopVideo;
  final VoidCallback onToggleFlash, onFlip, onRetry, onRetake, onEditRotate, onTogglePlayPause, onToggleMute, onConfirm;
  final VoidCallback? onToggleRecordingMute;

  const WebCameraDialogFrame({
    super.key,
    required this.videoView,
    this.previewView,
    required this.inlineError,
    this.hasPreview = false,
    this.isVideoPreview = false,
    this.isCropping = false,
    this.isVideoPlaying = true,
    this.isMuted = false,
    this.isRecordingMuted = false,
    this.isRecording = false,
    this.isVideoMode = false,
    this.previewAspectRatio,
    this.liveAspectRatio,
    required this.canCapture,
    this.showMobileHardwareControls = false,
    required this.canFlip,
    this.hasFlash = false,
    this.isFlashOn = false,
    this.flipTurns = 0,
    required this.loading,
    this.showGuide = true,
    this.allowVideo = true,
    this.recordingSeconds = 0,
    this.videoDurationSeconds = 1,
    this.videoPositionSeconds = 0,
    this.trimStart = 0,
    this.trimEnd = 1,
    this.zoomLevel = 1,
    this.photoRotation = 0,
    this.rotationTurns = 0,
    this.previewByteLength = 0,
    this.cropRect = const Rect.fromLTWH(0, 0, 1, 1),
    this.centerControlsDimDelay = const Duration(milliseconds: 2200),
    required this.onCropChanged,
    required this.onTrimChanged,
    this.onSeekVideo,
    required this.onModeToggle,
    required this.onClose,
    required this.onToggleZoom,
    required this.onTakePhoto,
    required this.onStartVideo,
    required this.onStopVideo,
    required this.onToggleFlash,
    required this.onFlip,
    required this.onRetry,
    required this.onRetake,
    required this.onEditRotate,
    required this.onTogglePlayPause,
    required this.onToggleMute,
    this.onToggleRecordingMute,
    required this.onConfirm,
  });

  @override
  State<WebCameraDialogFrame> createState() => _WebCameraDialogFrameState();
}

class _WebCameraDialogFrameState extends State<WebCameraDialogFrame> {
  bool _centerBright = true;
  Timer? _dimTimer;

  @override
  void didUpdateWidget(covariant WebCameraDialogFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hasPreview && widget.isVideoPreview) {
      if (!oldWidget.hasPreview || !oldWidget.isVideoPreview) {
        _centerBright = true;
        _armDimTimer();
      } else if (oldWidget.isVideoPlaying != widget.isVideoPlaying) {
        _centerBright = true;
        if (widget.isVideoPlaying) {
          _armDimTimer();
        } else {
          _dimTimer?.cancel();
        }
      }
    } else {
      _dimTimer?.cancel();
      _centerBright = true;
    }
  }

  void _armDimTimer() {
    _dimTimer?.cancel();
    if (!widget.isVideoPlaying) return;
    _dimTimer = Timer(widget.centerControlsDimDelay, () {
      if (mounted && widget.hasPreview && widget.isVideoPreview && widget.isVideoPlaying) {
        setState(() => _centerBright = false);
      }
    });
  }

  void _wakeCenterControls() {
    if (!_centerBright) setState(() => _centerBright = true);
    _armDimTimer();
  }

  @override
  void dispose() {
    _dimTimer?.cancel();
    super.dispose();
  }

  ({double stageAspect, double maxW, double maxPreviewH}) _computeStageLayout(Size sz) {
    final isLandscape = sz.width > sz.height;
    final liveTarget = isLandscape
        ? (widget.liveAspectRatio != null && widget.liveAspectRatio! > 1.0 ? widget.liveAspectRatio!.clamp(1.15, 1.85) : (4 / 3))
        : (3 / 4);
    final stageAspect = (widget.hasPreview && widget.previewAspectRatio != null)
        ? widget.previewAspectRatio!.clamp(0.45, 2.2)
        : liveTarget;
    final maxW = sz.width < 420 ? sz.width - 24 : (stageAspect > 1.05 ? (sz.width - 48).clamp(380.0, 560.0) : 380.0);
    final progressReserve = (widget.hasPreview && widget.isVideoPreview) ? 44.0 : 0.0;
    return (stageAspect: stageAspect, maxW: maxW, maxPreviewH: (sz.height - 136.0 - progressReserve).clamp(160.0, 480.0));
  }

  Widget _buildHeaderBar() {
    final showTopModeToggle = !widget.hasPreview && !widget.isRecording && widget.inlineError == null && !widget.loading && widget.allowVideo;
    final showRecordMute = !widget.hasPreview && widget.allowVideo && (widget.isVideoMode || widget.isRecording) && widget.onToggleRecordingMute != null;
    return SizedBox(
      height: 40,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (showRecordMute)
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                key: const Key('camera_record_mute_btn'),
                onPressed: widget.onToggleRecordingMute,
                tooltip: widget.isRecordingMuted ? 'Aktifkan Mikrofon Video' : 'Bisukan Mikrofon Video',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 44, height: 40),
                icon: Icon(widget.isRecordingMuted ? Icons.mic_off_rounded : Icons.mic_rounded, color: widget.isRecordingMuted ? const Color(0xFFFCA5A5) : Colors.white, size: 22),
              ),
            ),
          if (showTopModeToggle) CameraModeTogglePill(isVideoMode: widget.isVideoMode, onModeToggle: widget.onModeToggle),
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              key: const Key('web_camera_close_btn'),
              onPressed: widget.onClose,
              tooltip: 'Tutup Kamera',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 44, height: 40),
              icon: const Icon(Icons.close_rounded, color: Colors.white, size: 24),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVideoCenterPlayOverlay() => Positioned.fill(
    child: GestureDetector(
      key: const Key('camera_video_surface_tap'),
      behavior: HitTestBehavior.translucent,
      onTap: _wakeCenterControls,
      child: Center(
        child: AnimatedOpacity(
          key: const Key('camera_video_center_btn_opacity'),
          opacity: _centerBright ? 1.0 : 0.16,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          child: Material(
            color: const Color(0x73000000),
            shape: const CircleBorder(),
            child: InkWell(
              key: const Key('camera_video_play_btn'),
              onTap: () { _wakeCenterControls(); widget.onTogglePlayPause(); },
              customBorder: const CircleBorder(),
              child: SizedBox(
                width: 58,
                height: 58,
                child: Center(child: Icon(widget.isVideoPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 32)),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final animDur = disableAnim ? Duration.zero : const Duration(milliseconds: 300);
    final layout = _computeStageLayout(MediaQuery.sizeOf(context));
    final isVideoPrev = widget.hasPreview && widget.isVideoPreview;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): widget.onClose},
      child: Focus(
        autofocus: true,
        child: Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: AnimatedContainer(
            duration: animDur,
            curve: Curves.easeInOutCubic,
            width: layout.maxW,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeaderBar(),
                const SizedBox(height: 2),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: layout.maxPreviewH, minHeight: widget.hasPreview ? 0 : 160),
                  child: Align(
                    alignment: Alignment.center,
                    heightFactor: 1.0,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(end: layout.stageAspect),
                      duration: animDur,
                      curve: Curves.easeInOutCubic,
                      builder: (_, animatedAspect, child) => AspectRatio(aspectRatio: animatedAspect.clamp(0.45, 2.2), child: child),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CameraViewportOverlays(
                              activeMedia: widget.hasPreview ? widget.previewView : widget.videoView,
                              inlineError: widget.inlineError, hasPreview: widget.hasPreview, isVideoPreview: widget.isVideoPreview,
                              isCropping: widget.isCropping, isRecording: widget.isRecording, isVideoMode: widget.isVideoMode,
                              loading: widget.loading, showGuide: widget.showGuide, allowVideo: widget.allowVideo,
                              recordingSeconds: widget.recordingSeconds, photoRotation: widget.photoRotation, rotationTurns: widget.rotationTurns,
                              previewAspectRatio: widget.previewAspectRatio, cropRect: widget.cropRect, onCropChanged: widget.onCropChanged, onRetry: widget.onRetry,
                            ),
                            if (isVideoPrev) _buildVideoCenterPlayOverlay(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (isVideoPrev) ...[
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: EvidenceVideoControlBar(
                      positionSeconds: widget.videoPositionSeconds,
                      durationSeconds: widget.videoDurationSeconds,
                      isMuted: widget.isMuted,
                      onSeekToSeconds: (sec) { _wakeCenterControls(); widget.onSeekVideo?.call(sec); },
                      onToggleMute: () { _wakeCenterControls(); widget.onToggleMute(); },
                    ),
                  ),
                ],
                const SizedBox(height: 2),
                KalceriaCameraControlsBar(
                  hasPreview: widget.hasPreview, isVideoPreview: widget.isVideoPreview, isCropping: widget.isCropping,
                  isVideoPlaying: widget.isVideoPlaying, isMuted: widget.isMuted, isRecording: widget.isRecording,
                  isVideoMode: widget.isVideoMode, recordingSeconds: widget.recordingSeconds, zoomLevel: widget.zoomLevel,
                  canCapture: widget.canCapture, showMobileHardwareControls: widget.showMobileHardwareControls, canFlip: widget.canFlip,
                  hasFlash: widget.hasFlash, isFlashOn: widget.isFlashOn, flipTurns: widget.flipTurns,
                  onToggleZoom: widget.onToggleZoom, onTakePhoto: widget.onTakePhoto, onStartVideo: widget.onStartVideo,
                  onStopVideo: widget.onStopVideo, onToggleFlash: widget.onToggleFlash, onFlipCamera: widget.onFlip,
                  onRetake: widget.onRetake, onEditOrRotatePhoto: widget.onEditRotate, onTogglePlayPause: widget.onTogglePlayPause,
                  onToggleMute: widget.onToggleMute, onConfirm: widget.onConfirm,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
