import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../../app_error_logger.dart';
import '../media_capture_types.dart';
import '../media_mime_detector.dart';

const double kWebCameraZoom2xFactor = 1.65;

T _guardCamSync<T>(String area, T Function() op, T fallback) {
  try { return op(); }
  on web.DOMException catch (err) { ignoreExpectedCleanup(area, err); }
  on Exception catch (err) { ignoreExpectedCleanup(area, err); }
  on Error catch (err, st) { recordHandledError(area, err, st); }
  return fallback;
}

bool hasBrowserCameraApi() => _guardCamSync('media.web_cam_api', () {
  final nav = web.window.navigator as JSObject;
  if (!nav.has('mediaDevices')) return false;
  final md = nav.getProperty('mediaDevices'.toJS);
  return md != null && !md.isUndefinedOrNull && (md as JSObject).has('getUserMedia');
}, false);

/// Returns true only on mobile phones/tablets (excludes desktop/laptop browsers).
bool isWebMobileHardwareDevice() => _guardCamSync('media.web_mobile_check', () {
  final nav = web.window.navigator;
  final ua = nav.userAgent.toLowerCase();
  final mobileUa = ua.contains('android') || ua.contains('iphone') || ua.contains('ipad') || ua.contains('ipod') || ua.contains('mobile');
  final coarsePointer = web.window.matchMedia('(pointer: coarse)').matches;
  final touchPoints = nav.maxTouchPoints;
  return mobileUa && (coarsePointer || touchPoints > 0);
}, false);

void stopWebVideoStream(web.MediaStream? stream) {
  if (stream == null) return;
  _guardCamSync<void>('media.web_cam_stop', () {
    for (final track in stream.getTracks().toDart) {
      _guardCamSync<void>('media.web_track_stop', () { track.enabled = false; track.stop(); }, null);
    }
  }, null);
}

Future<int> countVideoInputDevices() async {
  try {
    final devices = await web.window.navigator.mediaDevices.enumerateDevices().toDart;
    return devices.toDart.where((d) => d.kind == 'videoinput').length;
  } on web.DOMException catch (err) { ignoreExpectedCleanup('media.web_enum_cams', err); return 0; }
  on Exception catch (err) { ignoreExpectedCleanup('media.web_enum_cams', err); return 0; }
  on Error catch (err, st) { recordHandledError('media.web_enum_cams', err, st); return 0; }
}

bool _isPermissionDeniedError(Object err) {
  final msg = '$err'.toLowerCase();
  return msg.contains('notallowed') || msg.contains('permission') || msg.contains('denied');
}

/// Acquires camera + mic stream via tiered constraints (fallback video-only when mic denied/missing).
Future<web.MediaStream> acquireWebCameraStream({required String facingMode, bool includeAudio = true}) async {
  final md = web.window.navigator.mediaDevices;
  final videoTiers = <Map<String, Object?>>[
    {'facingMode': facingMode, 'width': {'ideal': 1280}, 'height': {'ideal': 720}},
    {'width': {'ideal': 1280}, 'height': {'ideal': 720}},
  ];
  final audioCfg = {'echoCancellation': true, 'noiseSuppression': true, 'autoGainControl': true};

  Object? lastErr;
  for (final wantAudio in (includeAudio ? [true, false] : [false])) {
    for (final videoCfg in videoTiers) {
      try {
        return await md.getUserMedia(
          web.MediaStreamConstraints(video: videoCfg.jsify()!, audio: wantAudio ? audioCfg.jsify()! : false.toJS),
        ).toDart;
      } on web.DOMException catch (e) {
        lastErr = e; ignoreExpectedCleanup('media.web_cam_tier', e);
        if (_isPermissionDeniedError(e) && !wantAudio) throw classifyMediaPlatformError(e);
      } on Exception catch (e) {
        lastErr = e; ignoreExpectedCleanup('media.web_cam_tier', e);
        if (_isPermissionDeniedError(e) && !wantAudio) throw classifyMediaPlatformError(e);
      } on Error catch (e, st) { lastErr = e; recordHandledError('media.web_cam_tier', e, st); }
    }
  }
  try {
    return await md.getUserMedia(web.MediaStreamConstraints(video: true.toJS, audio: false.toJS)).toDart;
  } on web.DOMException catch (e, st) { recordHandledError('media.web_cam_acquire', e, st); throw classifyMediaPlatformError(lastErr ?? e); }
  on Exception catch (e, st) { recordHandledError('media.web_cam_acquire', e, st); throw classifyMediaPlatformError(lastErr ?? e); }
  on Error catch (e, st) { recordHandledError('media.web_cam_acquire', e, st); throw classifyMediaPlatformError(lastErr ?? e); }
}

bool probeWebTorchSupport(web.MediaStream? stream) => stream != null && _guardCamSync('media.web_torch_probe', () {
  final tracks = stream.getVideoTracks().toDart;
  if (tracks.isEmpty) return false;
  final track = tracks.first as JSObject;
  if (!track.has('getCapabilities')) return false;
  final caps = track.callMethod('getCapabilities'.toJS) as JSObject?;
  final torchVal = caps?.getProperty('torch'.toJS);
  return torchVal != null && (torchVal as JSBoolean).toDart;
}, false);

Future<bool> applyWebCameraTorch(web.MediaStream? stream, bool enabled) async {
  if (stream == null) return false;
  try {
    final tracks = stream.getVideoTracks().toDart;
    if (tracks.isEmpty) return false;
    final constraints = {'advanced': [{'torch': enabled}]}.jsify()! as web.MediaTrackConstraints;
    await tracks.first.applyConstraints(constraints).toDart;
    return enabled;
  } on web.DOMException catch (err) { ignoreExpectedCleanup('media.web_torch_set', err); return false; }
  on Exception catch (err) { ignoreExpectedCleanup('media.web_torch_set', err); return false; }
  on Error catch (err, st) { recordHandledError('media.web_torch_set', err, st); return false; }
}

/// Applies real hardware zoom when exposed by MediaTrack capabilities, falling back to GPU compositor CSS scale.
Future<bool> applyWebCameraZoom(
  web.MediaStream? stream,
  web.HTMLVideoElement? videoEl,
  int zoomLevel, {
  bool mirrorHorizontal = false,
}) async {
  var usedHardwareZoom = false;
  if (stream != null) {
    try {
      final tracks = stream.getVideoTracks().toDart;
      if (tracks.isNotEmpty) {
        final trackObj = tracks.first as JSObject;
        if (trackObj.has('getCapabilities')) {
          final caps = trackObj.callMethod('getCapabilities'.toJS) as JSObject?;
          final zoomCap = caps?.getProperty('zoom'.toJS);
          if (zoomCap != null && !zoomCap.isUndefinedOrNull) {
            final capObj = zoomCap as JSObject;
            final minZ = (capObj.getProperty('min'.toJS) as JSNumber?)?.toDartDouble ?? 1.0;
            final maxZ = (capObj.getProperty('max'.toJS) as JSNumber?)?.toDartDouble ?? 1.0;
            if (maxZ > minZ + 0.05) {
              final target = (zoomLevel >= 2 ? (minZ * kWebCameraZoom2xFactor) : minZ).clamp(minZ, maxZ);
              final constraints = {'advanced': [{'zoom': target}]}.jsify()! as web.MediaTrackConstraints;
              await tracks.first.applyConstraints(constraints).toDart;
              usedHardwareZoom = true;
            }
          }
        }
      }
    } on web.DOMException catch (err) { ignoreExpectedCleanup('media.web_zoom_hw', err); }
    on Exception catch (err) { ignoreExpectedCleanup('media.web_zoom_hw', err); }
    on Error catch (err, st) { recordHandledError('media.web_zoom_hw', err, st); }
  }
  applyWebVideoVisualTransform(videoEl, zoomLevel: usedHardwareZoom ? 1 : zoomLevel, mirrorHorizontal: mirrorHorizontal);
  return usedHardwareZoom;
}

void applyWebVideoVisualTransform(web.HTMLVideoElement? videoEl, {int zoomLevel = 1, bool mirrorHorizontal = false}) {
  if (videoEl == null) return;
  _guardCamSync<void>('media.web_video_transform', () {
    final s = zoomLevel >= 2 ? kWebCameraZoom2xFactor : 1.0;
    final sx = mirrorHorizontal ? -s : s;
    videoEl.style
      ..transition = 'transform 220ms cubic-bezier(0.22, 1, 0.36, 1)'
      ..transformOrigin = 'center center'
      ..transform = 'scale($sx, $s)';
  }, null);
}

void revokeWebObjectUrlSafe(String? url) {
  if (url == null) return;
  _guardCamSync<void>('media.web_revoke_url', () => web.URL.revokeObjectURL(url), null);
}

/// Captures a compact JPEG poster thumbnail directly from an active `<video>` element.
Uint8List? captureVideoPosterThumbnailBytes(
  web.HTMLVideoElement? video, {
  bool mirrorHorizontal = false,
  int zoomLevel = 1,
  int maxDim = 240,
}) => _guardCamSync<Uint8List?>('media.web_vid_thumb', () {
  if (video == null) return null;
  final vw = video.videoWidth;
  final vh = video.videoHeight;
  if (vw <= 0 || vh <= 0) return null;
  final scale = vw >= vh ? (maxDim / vw) : (maxDim / vh);
  final tw = (vw * scale).round().clamp(32, maxDim);
  final th = (vh * scale).round().clamp(32, maxDim);
  final canvas = web.HTMLCanvasElement()..width = tw..height = th;
  final ctx = canvas.context2D;
  if (mirrorHorizontal) {
    ctx.translate(tw.toDouble(), 0);
    ctx.scale(-1, 1);
  }
  if (zoomLevel >= 2) {
    final cw = vw / kWebCameraZoom2xFactor, ch = vh / kWebCameraZoom2xFactor;
    ctx.drawImage(video, (vw - cw) / 2, (vh - ch) / 2, cw, ch, 0, 0, tw.toDouble(), th.toDouble());
  } else {
    ctx.drawImage(video, 0, 0, tw.toDouble(), th.toDouble());
  }
  final dataUrl = canvas.toDataURL('image/jpeg', 0.82.toJS);
  final comma = dataUrl.indexOf(',');
  if (comma < 0) return null;
  final bytes = base64Decode(dataUrl.substring(comma + 1));
  return bytes.isEmpty ? null : bytes;
}, null);

/// Captures a still frame from an active `<video>` element to PNG bytes.
CapturedPhoto? captureVideoFrameToPhoto(
  web.HTMLVideoElement? video, {
  bool mirrorHorizontal = false,
  int zoomLevel = 1,
  bool hardwareZoomApplied = false,
}) {
  if (video == null) return null;
  final w = video.videoWidth;
  final h = video.videoHeight;
  if (w <= 0 || h <= 0) return null;

  final canvas = web.HTMLCanvasElement()..width = w..height = h;
  final ctx = canvas.context2D;
  if (mirrorHorizontal) {
    ctx.translate(w.toDouble(), 0);
    ctx.scale(-1, 1);
  }
  if (zoomLevel >= 2 && !hardwareZoomApplied) {
    final cw = w / kWebCameraZoom2xFactor, ch = h / kWebCameraZoom2xFactor;
    ctx.drawImage(video, (w - cw) / 2, (h - ch) / 2, cw, ch, 0, 0, w.toDouble(), h.toDouble());
  } else {
    ctx.drawImage(video, 0, 0, w.toDouble(), h.toDouble());
  }
  final dataUrl = canvas.toDataURL('image/png');
  final comma = dataUrl.indexOf(',');
  if (comma < 0) return null;
  final bytes = base64Decode(dataUrl.substring(comma + 1));
  if (bytes.isEmpty || detectCapturedImageMimeType(bytes) == null) return null;
  final name = 'kamera_${DateTime.now().millisecondsSinceEpoch}.png';
  return CapturedPhoto(path: name, fileName: name, bytes: bytes, base64Data: base64Encode(bytes), mimeType: 'image/png');
}
