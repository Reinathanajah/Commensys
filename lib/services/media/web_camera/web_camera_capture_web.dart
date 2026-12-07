import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/material.dart';
// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../../app_error_logger.dart';
import '../crop_image_encoder.dart';
import '../media_capture_types.dart';
import 'web_camera_dialog_frame.dart';
import 'web_camera_stream_helper.dart';
import 'web_media_recorder_helper.dart';
import 'web_video_trim_player.dart';

export 'web_camera_capture_stub.dart' show VideoTrimPreviewHandle;
export 'web_video_trim_player.dart' show buildPlatformVideoTrimPreview;

bool get isWebCameraSupported => hasBrowserCameraApi();

Future<CapturedPhoto?> openWebCameraCapture(BuildContext context, {bool allowVideo = true, bool preferVideo = false}) async {
  final out = await showDialog<({CapturedPhoto? photo, MediaCaptureException? error})>(
    context: context,
    barrierDismissible: false,
    barrierColor: const Color(0xCC0A1120),
    builder: (_) => _WebCameraDialog(allowVideo: allowVideo, preferVideo: preferVideo),
  );
  if (out == null) return null;
  if (out.error != null) throw out.error!;
  return out.photo;
}

class _WebCameraDialog extends StatefulWidget {
  final bool allowVideo, preferVideo;
  const _WebCameraDialog({required this.allowVideo, required this.preferVideo});
  @override State<_WebCameraDialog> createState() => _WebCameraDialogState();
}

class _WebCameraDialogState extends State<_WebCameraDialog> {
  final _rec = WebVideoRecorderSession();
  web.MediaStream? _stream;
  web.HTMLVideoElement? _liveEl, _prevEl;
  String _facing = 'environment';
  String? _error, _vidUrl;
  CapturedPhoto? _cap;
  Uint8List? _pendingVideoThumb;
  Timer? _guideTimer, _recTimer;
  bool _loading = true, _isMobileDevice = false, _canFlip = false, _hasFlash = false, _flashOn = false, _recOn = false, _guide = true;
  bool _vidMode = false, _cropping = false, _playing = true, _muted = false, _recMuted = false, _saving = false, _hwZoomActive = false;
  int _zoom = 1, _rotTurns = 0, _flipTurns = 0;
  double _recSec = 0, _dur = 1, _prevPosSec = 0, _trimS = 0, _trimE = 1;
  double? _capAspect, _liveStreamAspect;
  Rect _crop = const Rect.fromLTWH(0, 0, 1, 1);

  @override
  void initState() {
    super.initState();
    _vidMode = widget.allowVideo && widget.preferVideo;
    _isMobileDevice = isWebMobileHardwareDevice();
    _guideTimer = Timer(const Duration(seconds: 2), () { if (mounted) setState(() => _guide = false); });
    unawaited(_initStream());
  }

  Future<void> _initStream() async {
    if (!mounted) return;
    setState(() { _loading = true; _error = null; _flashOn = false; });
    stopWebVideoStream(_stream);
    _stream = null;
    try {
      final stream = await acquireWebCameraStream(facingMode: _facing, includeAudio: widget.allowVideo);
      if (!mounted) { stopWebVideoStream(stream); return; }
      _stream = stream;
      _applyRecordingAudioMute();
      _liveEl?.srcObject = stream;
      _liveEl?.play();
      final cams = await countVideoInputDevices();
      final hwZoom = await applyWebCameraZoom(stream, _liveEl, _zoom, mirrorHorizontal: _facing == 'user');
      if (mounted) {
        setState(() {
          _hwZoomActive = hwZoom;
          _canFlip = _isMobileDevice && cams >= 2;
          _hasFlash = _isMobileDevice && probeWebTorchSupport(stream);
          _loading = false;
        });
      }
    } on MediaCaptureException catch (e) {
      if (!mounted) return;
      if (e.kind == MediaCaptureFailureKind.permissionDenied) { Navigator.of(context).pop((photo: null, error: e)); return; }
      setState(() { _loading = false; _error = e.message; });
    } on web.DOMException catch (e, st) { _setCamError(e, st); }
    on Exception catch (e, st) { _setCamError(e, st); }
    on Error catch (e, st) { _setCamError(e, st); }
  }

  void _setCamError(Object e, StackTrace st) {
    recordHandledError('media.web_cam_open', e, st);
    if (mounted) setState(() { _loading = false; _error = 'Kamera tidak dapat dibuka: $e'; });
  }

  void _revokeVidUrl() { revokeWebObjectUrlSafe(_vidUrl); _vidUrl = null; }

  double? _liveAspect() {
    final w = _liveEl?.videoWidth ?? 0, h = _liveEl?.videoHeight ?? 0;
    return (w > 0 && h > 0) ? (w / h) : _liveStreamAspect;
  }

  void _takePhoto() {
    if (_loading || _error != null || _cap != null) return;
    final p = captureVideoFrameToPhoto(
      _liveEl,
      mirrorHorizontal: _facing == 'user',
      zoomLevel: _zoom,
      hardwareZoomApplied: _hwZoomActive,
    );
    if (p == null) { setState(() => _error = 'Frame kamera belum siap. Coba lagi.'); return; }
    setState(() { _cap = p; _capAspect = _liveAspect(); _rotTurns = 0; _cropping = false; _crop = const Rect.fromLTWH(0, 0, 1, 1); });
    unawaited(decodeImageDimensions(p.bytes).then((d) { if (mounted && d != null && d.height > 0) setState(() => _capAspect = d.width / d.height); }));
  }

  void _applyRecordingAudioMute() {
    final s = _stream;
    if (s == null) return;
    for (final track in s.getAudioTracks().toDart) {
      track.enabled = !_recMuted;
    }
  }

  void _toggleRecordingMute() {
    setState(() => _recMuted = !_recMuted);
    _applyRecordingAudioMute();
  }

  void _togglePreviewMute() {
    final next = !_muted;
    setState(() => _muted = next);
    final v = _prevEl;
    if (v != null) {
      v.muted = next;
      v.defaultMuted = next;
      v.volume = next ? 0.0 : 1.0;
      if (!next && _playing && v.paused) {
        unawaited(v.play().toDart.catchError((Object _) => null));
      }
    }
  }

  void _startVideo() {
    if (!widget.allowVideo || _loading || _error != null || _recOn || _stream == null) return;
    _applyRecordingAudioMute();
    _pendingVideoThumb = captureVideoPosterThumbnailBytes(_liveEl, mirrorHorizontal: _facing == 'user', zoomLevel: _hwZoomActive ? 1 : _zoom);
    _rec.start(_stream!);
    _recTimer?.cancel();
    setState(() { _recOn = true; _recSec = 0; _guide = false; });
    _recTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted || !_recOn) return;
      if (_recSec + 0.1 >= 60.0) { unawaited(_stopVideo()); } else { setState(() => _recSec += 0.1); }
    });
  }

  Future<void> _stopVideo() async {
    _recTimer?.cancel();
    if (!_recOn) return;
    final liveThumb = _pendingVideoThumb ?? captureVideoPosterThumbnailBytes(_liveEl, mirrorHorizontal: _facing == 'user', zoomLevel: _hwZoomActive ? 1 : _zoom);
    setState(() => _recOn = false);
    final res = await _rec.stop();
    if (!mounted || res == null) return;
    _vidUrl = res.previewUrl;
    final withThumb = res.photo.copyWith(thumbnailBytes: liveThumb);
    setState(() { _cap = withThumb; _capAspect = _liveAspect(); _dur = withThumb.durationSeconds ?? 1.0; _prevPosSec = 0; _trimS = 0; _trimE = 1; _rotTurns = 0; _playing = true; _muted = _recMuted; });
  }

  Future<void> _toggleZoom() async {
    final next = _zoom == 1 ? 2 : 1;
    setState(() => _zoom = next);
    final hwZoom = await applyWebCameraZoom(_stream, _liveEl, next, mirrorHorizontal: _facing == 'user');
    if (mounted) setState(() => _hwZoomActive = hwZoom);
  }

  Future<void> _toggleFlash() async {
    if (!_hasFlash) return;
    final wantOn = !_flashOn;
    if (!wantOn) {
      await applyWebCameraTorch(_stream, false);
      if (mounted) setState(() => _flashOn = false);
      return;
    }
    final ok = await applyWebCameraTorch(_stream, true);
    if (mounted) setState(() => _flashOn = ok);
  }

  void _flipCamera() {
    if (_loading || !_canFlip) return;
    if (_flashOn) unawaited(applyWebCameraTorch(_stream, false));
    setState(() { _flipTurns += 1; _flashOn = false; });
    _facing = _facing == 'environment' ? 'user' : 'environment';
    unawaited(_initStream());
  }

  void _retake() {
    _revokeVidUrl();
    _pendingVideoThumb = null;
    setState(() { _cap = null; _capAspect = null; _rotTurns = 0; _cropping = false; _crop = const Rect.fromLTWH(0, 0, 1, 1); _prevPosSec = 0; _trimS = 0; _trimE = 1; });
    if (_liveEl != null && _stream != null) {
      _liveEl!.srcObject = _stream;
      _liveEl!.play();
      applyWebVideoVisualTransform(_liveEl, zoomLevel: _hwZoomActive ? 1 : _zoom, mirrorHorizontal: _facing == 'user');
    }
  }

  Future<void> _confirm() async {
    final cap = _cap;
    if (cap == null || _saving) return;
    setState(() => _saving = true);
    try {
      final finalThumb = cap.isVideo ? (captureVideoPosterThumbnailBytes(_prevEl) ?? cap.thumbnailBytes) : null;
      final out = await finalizeCapturedWebMedia(
        cap,
        cropRect: _crop,
        rotDeg: (_rotTurns * 90) % 360,
        durationSec: _dur,
        trimStart: _trimS,
        trimEnd: _trimE,
        thumbnailBytes: finalThumb,
      );
      _teardown();
      if (mounted) Navigator.of(context).pop((photo: out, error: null));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _teardown() {
    _guideTimer?.cancel();
    _recTimer?.cancel();
    _rec.dispose();
    if (_flashOn) unawaited(applyWebCameraTorch(_stream, false));
    _revokeVidUrl();
    stopWebVideoStream(_stream);
    _stream = null;
  }

  @override void dispose() { _teardown(); super.dispose(); }

  void _seekPreviewVideo(double sec) {
    final target = sec.clamp(0.0, _dur > 0 ? _dur : 1.0);
    setState(() => _prevPosSec = target);
    if (_prevEl != null && target.isFinite) _prevEl!.currentTime = target;
  }

  void _togglePreviewPlayPause() {
    final v = _prevEl;
    if (v == null) return;
    if (_playing) { v.pause(); } else { unawaited(v.play().toDart.catchError((Object _) => null)); }
    setState(() => _playing = !_playing);
  }

  Widget? _buildPreviewView(CapturedPhoto? cap) {
    if (cap == null) return null;
    if (!cap.isVideo) return Image.memory(cap.bytes, fit: BoxFit.contain);
    return buildRecordedWebVideoView(
      srcUrl: _vidUrl ?? '',
      muted: _muted,
      getStartSec: () => 0.0,
      getEndSec: () => _dur,
      onAspectKnown: (ar) { if (mounted) setState(() => _capAspect = ar); },
      onDurationKnown: (d) { if (mounted) setState(() => _dur = d); },
      onPositionChanged: (t) { if (mounted && t.isFinite) setState(() => _prevPosSec = t.clamp(0.0, _dur > 0 ? _dur : t)); },
      onPlayingChanged: (p) { if (mounted && _playing != p) setState(() => _playing = p); },
      onReady: (v) { _prevEl = v; v.muted = _muted; v.defaultMuted = _muted; v.volume = _muted ? 0.0 : 1.0; },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cap = _cap;
    final rotDeg = (_rotTurns * 90) % 360;
    final rotAr = (_capAspect != null && _capAspect! > 0) ? (((rotDeg ~/ 90) % 2 == 1) ? (1.0 / _capAspect!) : _capAspect!) : null;
    return WebCameraDialogFrame(
      inlineError: _error, hasPreview: cap != null, isVideoPreview: cap?.isVideo == true,
      isCropping: _cropping, isVideoPlaying: _playing, isMuted: _muted, isRecordingMuted: _recMuted,
      isRecording: _recOn, isVideoMode: _vidMode, previewAspectRatio: rotAr, liveAspectRatio: _liveStreamAspect,
      canCapture: !_loading && _error == null && !_saving, showMobileHardwareControls: _isMobileDevice,
      canFlip: _canFlip, hasFlash: _hasFlash, isFlashOn: _flashOn, flipTurns: _flipTurns,
      loading: _loading, showGuide: _guide, allowVideo: widget.allowVideo,
      recordingSeconds: _recSec, videoDurationSeconds: _dur, videoPositionSeconds: _prevPosSec,
      trimStart: _trimS, trimEnd: _trimE, zoomLevel: _zoom, photoRotation: rotDeg,
      rotationTurns: _rotTurns, previewByteLength: cap?.sizeBytes ?? 0, cropRect: _crop,
      onCropChanged: (r) => setState(() => _crop = r),
      onTrimChanged: (_, _, {activeHandle}) {},
      onSeekVideo: _seekPreviewVideo,
      onModeToggle: (v) => setState(() => _vidMode = v),
      onClose: () { _teardown(); Navigator.of(context).pop(); },
      onToggleZoom: () => unawaited(_toggleZoom()),
      onTakePhoto: _takePhoto,
      onStartVideo: _startVideo,
      onStopVideo: () => unawaited(_stopVideo()),
      onToggleFlash: () => unawaited(_toggleFlash()),
      onFlip: _flipCamera,
      onRetry: _initStream,
      onRetake: _retake,
      onEditRotate: () {},
      onTogglePlayPause: _togglePreviewPlayPause,
      onToggleMute: _togglePreviewMute,
      onToggleRecordingMute: _toggleRecordingMute,
      onConfirm: _confirm,
      previewView: _buildPreviewView(cap),
      videoView: buildLiveWebCameraView(
        stream: _stream,
        zoomLevel: _hwZoomActive ? 1 : _zoom,
        mirrorHorizontal: _facing == 'user',
        onAspectKnown: (ar) { if (mounted && _liveStreamAspect != ar) setState(() => _liveStreamAspect = ar); },
        onReady: (v) => _liveEl = v,
      ),
    );
  }
}
