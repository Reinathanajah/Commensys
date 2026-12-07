import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/material.dart';
// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../../app_error_logger.dart';
import '../crop_image_encoder.dart';
import '../media_capture_types.dart';
import 'web_camera_capture_stub.dart' show VideoTrimPreviewHandle;
import 'web_camera_stream_helper.dart';

class WebHtmlVideoPreviewHandle implements VideoTrimPreviewHandle {
  final web.HTMLVideoElement video;
  final String? ownedObjectUrl;
  bool _disposed = false;
  WebHtmlVideoPreviewHandle(this.video, {this.ownedObjectUrl});

  @override Future<void> play() async { if (!_disposed) await video.play().toDart; }
  @override Future<void> pause() async { if (!_disposed) video.pause(); }
  @override Future<void> seekTo(double s) async { if (!_disposed && s.isFinite && s >= 0) video.currentTime = s; }
  @override Future<void> setMuted(bool m) async {
    if (_disposed) return;
    video.muted = m;
    video.defaultMuted = m;
    video.volume = m ? 0.0 : 1.0;
    if (!m && !video.paused) {
      try { await video.play().toDart; }
      on Object catch (err) { ignoreExpectedCleanup('media.web_unmute_play', err); }
    }
  }
  @override void dispose() {
    if (_disposed) return;
    _disposed = true;
    try { video.pause(); video.removeAttribute('src'); video.srcObject = null; video.load(); }
    on web.DOMException catch (err) { ignoreExpectedCleanup('media.web_trim_video', err); }
    on Exception catch (err) { ignoreExpectedCleanup('media.web_trim_video', err); }
    on StateError catch (err) { ignoreExpectedCleanup('media.web_trim_video', err); }
    revokeWebObjectUrlSafe(ownedObjectUrl);
  }
}

void attachTrimmedVideoListeners(
  web.HTMLVideoElement video, {
  required double Function() getStartSec, required double Function() getEndSec,
  required ValueChanged<double> onDurationKnown, ValueChanged<double>? onAspectKnown,
  ValueChanged<double>? onPositionChanged, ValueChanged<bool>? onPlayingChanged, bool loopTrimBounds = true,
}) {
  var durationProbed = false;
  void probe() {
    final vw = video.videoWidth, vh = video.videoHeight;
    if (onAspectKnown != null && vw > 0 && vh > 0) onAspectKnown(vw / vh);
    final d = video.duration;
    if (d.isFinite && d > 0) { onDurationKnown(d); }
    else if (!durationProbed && d.isInfinite) { durationProbed = true; video.currentTime = 1e101; }
  }
  video.onloadedmetadata = (web.Event _) { probe(); }.toJS;
  video.ondurationchange = (web.Event _) { probe(); }.toJS;
  video.onplay = (web.Event _) { onPlayingChanged?.call(true); }.toJS;
  video.onpause = (web.Event _) { onPlayingChanged?.call(false); }.toJS;
  video.onended = (web.Event _) { onPlayingChanged?.call(false); }.toJS;
  video.ontimeupdate = (web.Event _) {
    onPositionChanged?.call(video.currentTime);
    if (!loopTrimBounds) return;
    final end = getEndSec(), start = getStartSec();
    if (end > start && (video.currentTime >= end - 0.05 || video.currentTime < start - 0.05)) video.currentTime = start;
  }.toJS;
}

Widget buildLiveWebCameraView({
  required web.MediaStream? stream,
  required ValueChanged<web.HTMLVideoElement> onReady,
  ValueChanged<double>? onAspectKnown,
  int zoomLevel = 1,
  bool mirrorHorizontal = false,
}) => HtmlElementView.fromTagName(tagName: 'video', onElementCreated: (Object el) {
      final v = el as web.HTMLVideoElement..autoplay = true..muted = true..playsInline = true;
      v.style..width = '100%'..height = '100%'..objectFit = 'cover'..pointerEvents = 'none';
      void reportAspect() {
        final vw = v.videoWidth, vh = v.videoHeight;
        if (onAspectKnown != null && vw > 0 && vh > 0) onAspectKnown(vw / vh);
      }
      v.onloadedmetadata = (web.Event _) { reportAspect(); }.toJS;
      v.onresize = (web.Event _) { reportAspect(); }.toJS;
      applyWebVideoVisualTransform(v, zoomLevel: zoomLevel, mirrorHorizontal: mirrorHorizontal);
      onReady(v);
      if (stream != null) { v.srcObject = stream; v.play(); }
    });

Widget buildRecordedWebVideoView({
  required String srcUrl,
  required bool muted,
  required double Function() getStartSec,
  required double Function() getEndSec,
  required ValueChanged<double> onDurationKnown,
  ValueChanged<double>? onAspectKnown,
  ValueChanged<double>? onPositionChanged,
  ValueChanged<bool>? onPlayingChanged,
  required ValueChanged<web.HTMLVideoElement> onReady,
}) => HtmlElementView.fromTagName(tagName: 'video', onElementCreated: (Object el) {
      final v = el as web.HTMLVideoElement
        ..src = srcUrl
        ..autoplay = true
        ..loop = true
        ..playsInline = true
        ..muted = muted
        ..defaultMuted = muted
        ..volume = muted ? 0.0 : 1.0;
      v.style..width = '100%'..height = '100%'..objectFit = 'contain'..pointerEvents = 'none';
      attachTrimmedVideoListeners(
        v,
        getStartSec: getStartSec,
        getEndSec: getEndSec,
        onDurationKnown: onDurationKnown,
        onAspectKnown: onAspectKnown,
        onPositionChanged: onPositionChanged,
        onPlayingChanged: onPlayingChanged,
        loopTrimBounds: false,
      );
      onReady(v);
    });

Widget buildPlatformVideoTrimPreview({
  required CapturedPhoto item, required double trimStart, required double trimEnd,
  required ValueChanged<double> onDurationKnown, required ValueChanged<VideoTrimPreviewHandle> onHandleReady,
  ValueChanged<double>? onAspectKnown, ValueChanged<double>? onPositionChanged, ValueChanged<bool>? onPlayingChanged,
  bool autoPlay = false, bool controls = false,
}) => _WebVideoTrimPlayer(
  item: item, trimStart: trimStart, trimEnd: trimEnd, onDurationKnown: onDurationKnown, onHandleReady: onHandleReady,
  onAspectKnown: onAspectKnown, onPositionChanged: onPositionChanged, onPlayingChanged: onPlayingChanged, autoPlay: autoPlay, controls: controls,
);

class _WebVideoTrimPlayer extends StatefulWidget {
  final CapturedPhoto item;
  final double trimStart, trimEnd;
  final ValueChanged<double> onDurationKnown;
  final ValueChanged<VideoTrimPreviewHandle> onHandleReady;
  final ValueChanged<double>? onAspectKnown, onPositionChanged;
  final ValueChanged<bool>? onPlayingChanged;
  final bool autoPlay, controls;
  const _WebVideoTrimPlayer({required this.item, required this.trimStart, required this.trimEnd, required this.onDurationKnown, required this.onHandleReady, this.onAspectKnown, this.onPositionChanged, this.onPlayingChanged, required this.autoPlay, required this.controls});
  @override State<_WebVideoTrimPlayer> createState() => _WebVideoTrimPlayerState();
}

class _WebVideoTrimPlayerState extends State<_WebVideoTrimPlayer> {
  WebHtmlVideoPreviewHandle? _handle;
  late String _srcUrl;
  String? _ownedUrl;
  late double _duration;

  @override void initState() {
    super.initState();
    _duration = (widget.item.durationSeconds ?? 10.0).clamp(1.0, 60.0);
    if (widget.item.bytes.isNotEmpty) {
      _ownedUrl = web.URL.createObjectURL(web.Blob(<JSAny>[widget.item.bytes.toJS].toJS, web.BlobPropertyBag(type: widget.item.mimeType)));
      _srcUrl = _ownedUrl!;
    } else { _srcUrl = widget.item.path; }
  }

  @override void dispose() { _handle?.dispose(); super.dispose(); }

  @override Widget build(BuildContext context) => HtmlElementView.fromTagName(tagName: 'video', onElementCreated: (Object el) {
        final hasTrim = widget.trimStart > 0.005 || widget.trimEnd < 0.995;
        final v = el as web.HTMLVideoElement
          ..src = _srcUrl
          ..autoplay = widget.autoPlay || (!widget.controls && hasTrim)
          ..loop = (!widget.controls && hasTrim)
          ..playsInline = true
          ..muted = false
          ..defaultMuted = false
          ..volume = 1.0
          ..controls = widget.controls
          ..preload = 'metadata';
        v.style..width = '100%'..height = '100%'..objectFit = 'contain'..pointerEvents = 'none';
        attachTrimmedVideoListeners(
          v, getStartSec: () => widget.trimStart * _duration, getEndSec: () => widget.trimEnd * _duration,
          onAspectKnown: (ar) { if (mounted) widget.onAspectKnown?.call(ar); },
          onPositionChanged: (t) { if (mounted) widget.onPositionChanged?.call(t); },
          onPlayingChanged: (p) { if (mounted) widget.onPlayingChanged?.call(p); },
          onDurationKnown: (d) { _duration = d; if (mounted) widget.onDurationKnown(d); },
          loopTrimBounds: !widget.controls && hasTrim,
        );
        _handle = WebHtmlVideoPreviewHandle(v, ownedObjectUrl: _ownedUrl);
        widget.onHandleReady(_handle!);
      });
}

Future<CapturedPhoto> finalizeCapturedWebMedia(
  CapturedPhoto cap, {
  required Rect cropRect,
  required int rotDeg,
  required double durationSec,
  required double trimStart,
  required double trimEnd,
  Uint8List? thumbnailBytes,
}) async {
  final cropped = cropRect.left > 0.005 || cropRect.top > 0.005 || cropRect.right < 0.995 || cropRect.bottom < 0.995;
  if (!cap.isVideo && (rotDeg % 360 != 0 || cropped)) {
    return cropAndEncodePhoto(cap.bytes, normalizedCrop: cropRect, quarterTurns: (rotDeg ~/ 90) % 4, maxOutputPx: 1280, maxBytes: kMaxPhotoUploadBytes, sourcePath: cap.path, sourceFileName: cap.fileName);
  }
  if (cap.isVideo) {
    final ts = trimStart * durationSec, te = trimEnd * durationSec;
    return cap.copyWith(
      durationSeconds: (te - ts).clamp(1.0, durationSec),
      trimStartSeconds: ts,
      trimEndSeconds: te,
      rotationDegrees: rotDeg % 360,
      thumbnailBytes: thumbnailBytes ?? cap.thumbnailBytes,
    );
  }
  return cap;
}
