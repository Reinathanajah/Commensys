import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../app_error_logger.dart';

/// Shared browser JS-interop boundary helper guarding synchronous DOM/WebRTC calls.
T? guardCallWebDom<T>(String area, T Function() op) {
  try {
    return op();
  } on web.DOMException catch (err) { ignoreExpectedCleanup(area, err); }
  on Exception catch (err) { ignoreExpectedCleanup(area, err); }
  on Error catch (err, st) { recordHandledError(area, err, st); }
  return null;
}

class AcquiredCallMedia {
  final web.MediaStream? stream;
  final bool hasVideo, hasMultipleCameras;
  final String? error;
  const AcquiredCallMedia({this.stream, this.hasVideo = false, this.hasMultipleCameras = false, this.error});
}

bool isCompactMobileViewport() => web.window.innerWidth <= 820;

Future<bool> detectMultipleCameras() async {
  try {
    final devices = await web.window.navigator.mediaDevices.enumerateDevices().toDart;
    return devices.toDart.where((d) => d.kind == 'videoinput').length > 1;
  } on web.DOMException catch (err) { ignoreExpectedCleanup('calls.web_enum_cams', err); return isCompactMobileViewport(); }
  on Exception catch (err) { ignoreExpectedCleanup('calls.web_enum_cams', err); return isCompactMobileViewport(); }
  on Error catch (err, st) { recordHandledError('calls.web_enum_cams', err, st); return isCompactMobileViewport(); }
}

JSAny _buildVideoConstraints(String facingMode, bool mobile, {bool lowRes = false}) {
  final portrait = web.window.innerHeight >= web.window.innerWidth;
  return <String, Object>{
    'facingMode': {'ideal': facingMode},
    'width': {'ideal': lowRes ? 640 : (mobile && portrait ? 720 : 1280)},
    'height': {'ideal': lowRes ? 480 : (mobile && portrait ? 1280 : 720)},
    'frameRate': {'ideal': lowRes ? 20 : 30, 'max': 30},
  }.jsify()!;
}

web.MediaStream? _createSilentAudioFallback() => guardCallWebDom<web.MediaStream?>('calls.web_silent_audio', () {
  final win = web.window as JSObject;
  final ctor = win.getProperty('AudioContext'.toJS) ?? win.getProperty('webkitAudioContext'.toJS);
  if (ctor == null || ctor.isUndefinedOrNull) return null;
  final ctx = (ctor as JSFunction).callAsConstructor<JSObject>();
  final dst = ctx.callMethod('createMediaStreamDestination'.toJS) as JSObject;
  final osc = ctx.callMethod('createOscillator'.toJS) as JSObject;
  final gain = ctx.callMethod('createGain'.toJS) as JSObject;
  (gain.getProperty('gain'.toJS) as JSObject).setProperty('value'.toJS, 0.00001.toJS);
  osc.callMethod('connect'.toJS, gain);
  gain.callMethod('connect'.toJS, dst);
  osc.callMethod('start'.toJS);
  return dst.getProperty('stream'.toJS) as web.MediaStream?;
});

bool _isPermDenied(Object err) => '$err'.contains('NotAllowed') || '$err'.contains('PermissionDenied');

Future<AcquiredCallMedia> acquireCallMediaStream({required bool wantVideo, String facingMode = 'user'}) async {
  final md = web.window.navigator.mediaDevices;
  final audio = <String, Object>{'echoCancellation': true, 'noiseSuppression': true, 'autoGainControl': true}.jsify()!;
  final mobile = isCompactMobileViewport(), multiCam = await detectMultipleCameras();
  if (wantVideo) {
    for (final low in const [false, true]) {
      try {
        final s = await md.getUserMedia(web.MediaStreamConstraints(audio: audio, video: _buildVideoConstraints(facingMode, mobile, lowRes: low))).toDart;
        return AcquiredCallMedia(stream: s, hasVideo: true, hasMultipleCameras: multiCam);
      } on web.DOMException catch (err) { ignoreExpectedCleanup('calls.web_video_tier', err); if (_isPermDenied(err)) break; }
      on Exception catch (err) { ignoreExpectedCleanup('calls.web_video_tier', err); if (_isPermDenied(err)) break; }
      on Error catch (err, st) { recordHandledError('calls.web_video_tier', err, st); break; }
    }
  }
  try {
    return AcquiredCallMedia(stream: await md.getUserMedia(web.MediaStreamConstraints(audio: audio, video: false.toJS)).toDart, hasVideo: false, hasMultipleCameras: multiCam);
  } on web.DOMException catch (err, st) {
    return _fallbackOrPermError(err, st, multiCam);
  } on Exception catch (err, st) {
    return _fallbackOrPermError(err, st, multiCam);
  } on Error catch (err, st) {
    return _fallbackOrPermError(err, st, multiCam);
  }
}

AcquiredCallMedia _fallbackOrPermError(Object err, StackTrace st, bool multiCam) {
  recordHandledError('calls.web_audio_acq', err, st);
  if (_isPermDenied(err)) return AcquiredCallMedia(error: 'Izin mikrofon/kamera ditolak browser: $err');
  final silent = _createSilentAudioFallback();
  return silent != null ? AcquiredCallMedia(stream: silent, hasVideo: false, hasMultipleCameras: multiCam) : AcquiredCallMedia(error: 'Perangkat audio tidak tersedia: $err');
}

Future<List<String>> listVideoInputDeviceIds() async {
  try {
    final devices = await web.window.navigator.mediaDevices.enumerateDevices().toDart;
    return [
      for (final d in devices.toDart)
        if (d.kind == 'videoinput' && d.deviceId.isNotEmpty) d.deviceId,
    ];
  } on Object catch (err) {
    ignoreExpectedCleanup('calls.web_list_cams', err);
    return const [];
  }
}

Future<web.MediaStreamTrack?> acquireReplacementVideoTrack(String facingMode, {String? deviceId}) async {
  try {
    final videoConstraints = (deviceId != null && deviceId.isNotEmpty)
        ? <String, Object>{
            'deviceId': {'exact': deviceId},
            'width': {'ideal': 1280},
            'height': {'ideal': 720},
            'frameRate': {'ideal': 30, 'max': 30},
          }.jsify()!
        : _buildVideoConstraints(facingMode, isCompactMobileViewport());
    final s = await web.window.navigator.mediaDevices.getUserMedia(web.MediaStreamConstraints(audio: false.toJS, video: videoConstraints)).toDart;
    final tracks = s.getVideoTracks().toDart;
    for (var i = 1; i < tracks.length; i++) { tracks[i].stop(); }
    return tracks.isEmpty ? null : tracks.first;
  } on web.DOMException catch (err) { ignoreExpectedCleanup('calls.web_replace_cam', err); return null; }
  on Exception catch (err) { ignoreExpectedCleanup('calls.web_replace_cam', err); return null; }
  on Error catch (err, st) { recordHandledError('calls.web_replace_cam', err, st); return null; }
}

void stopMediaStream(web.MediaStream? stream) {
  if (stream != null) guardCallWebDom('calls.web_stop_stream', () { for (final t in stream.getTracks().toDart) { t.stop(); } });
}

void scheduleVideoPlaybackResume(web.HTMLMediaElement el) {
  web.window.requestAnimationFrame(
    ((num _) {
      guardCallWebDom('calls.web_raf_play', () {
        final src = (el as JSObject).getProperty('srcObject'.toJS);
        if (src != null && !src.isUndefinedOrNull) {
          unawaited(el.play().toDart.catchError((Object err) {
            ignoreExpectedCleanup('calls.web_raf_play_err', err);
            return null;
          }));
        }
      });
    }).toJS,
  );
}

void applyLocalVideoVisualStyle(
  web.HTMLVideoElement el, {
  required bool mirrored,
  required double blurSigma,
}) {
  guardCallWebDom('calls.web_video_style', () {
    final sigma = blurSigma < 0 ? 0.0 : blurSigma;
    el.style.transition = 'filter 260ms ease-out, transform 260ms ease-out';
    el.style.filter = sigma > 0.01 ? 'blur(${sigma.toStringAsFixed(1)}px)' : 'none';
    if (mirrored && sigma > 0.01) {
      el.style.transform = 'scaleX(-1) scale(1.04)';
    } else if (mirrored) {
      el.style.transform = 'scaleX(-1)';
    } else if (sigma > 0.01) {
      el.style.transform = 'scale(1.04)';
    } else {
      el.style.transform = 'none';
    }
  });
}

void attachStreamToElement(web.HTMLMediaElement el, web.MediaStream? stream, {bool forceReplay = false}) {
  guardCallWebDom('calls.web_attach_stream', () {
    final obj = el as JSObject;
    final current = obj.getProperty('srcObject'.toJS);
    if (forceReplay && current == stream && stream != null) {
      obj.setProperty('srcObject'.toJS, null);
    }
    if (forceReplay || current != stream) {
      obj.setProperty('srcObject'.toJS, stream);
    }
    if (stream != null) {
      unawaited(el.play().toDart.catchError((Object err) {
        ignoreExpectedCleanup('calls.web_play', err);
        return null;
      }));
      scheduleVideoPlaybackResume(el);
    }
  });
}

void bindWebForegroundWake(VoidCallback? onWake) {
  web.document.addEventListener('visibilitychange', ((web.Event _) { if (web.document.visibilityState == 'visible') onWake?.call(); }).toJS);
  web.window.addEventListener('focus', ((web.Event _) => onWake?.call()).toJS);
}

List<Map<String, dynamic>> normalizeCallIceServers(List<Map<String, dynamic>> raw) {
  final out = <Map<String, dynamic>>[];
  for (final item in raw) {
    final u = item['urls'];
    final parts = (u is List ? u : [u]).expand((x) => '${x ?? ''}'.split(RegExp(r'[\s,]+'))).where((s) => s.startsWith('stun:') || s.startsWith('stuns:') || s.startsWith('turn:') || s.startsWith('turns:')).toList();
    if (parts.isNotEmpty) out.add({...item, 'urls': parts});
  }
  return out.isNotEmpty ? out : const [{'urls': ['stun:stun.l.google.com:19302', 'stun:stun1.l.google.com:19302']}];
}

void registerCallHtmlElementFactories({
  required String localViewType, required String remoteViewType,
  required web.HTMLVideoElement localVideo, required web.HTMLVideoElement remoteVideo,
}) {
  localVideo..autoplay = true..muted = true..playsInline = true..style.width = '100%'..style.height = '100%'..style.objectFit = 'cover'..style.pointerEvents = 'none'..style.transform = 'scaleX(-1)';
  remoteVideo..autoplay = true..muted = true..playsInline = true..style.width = '100%'..style.height = '100%'..style.objectFit = 'cover'..style.pointerEvents = 'none';
  ui_web.platformViewRegistry.registerViewFactory(localViewType, (_) {
    scheduleVideoPlaybackResume(localVideo);
    return localVideo;
  });
  ui_web.platformViewRegistry.registerViewFactory(remoteViewType, (_) {
    scheduleVideoPlaybackResume(remoteVideo);
    return remoteVideo;
  });
}

List<web.MediaStreamTrack> collectLiveVideoTracks(web.MediaStream? stream) {
  if (stream == null) return const [];
  final live = <web.MediaStreamTrack>[];
  for (final t in stream.getVideoTracks().toDart) {
    if (t.readyState == 'live') {
      live.add(t);
    } else {
      guardCallWebDom('calls.web_prune_dead_video', () {
        t.stop();
        stream.removeTrack(t);
      });
    }
  }
  return live;
}

String? readTrackDeviceId(web.MediaStreamTrack track) => guardCallWebDom<String?>(
      'calls.web_dev_id',
      () => (track.getSettings() as JSObject).getProperty('deviceId'.toJS).dartify()?.toString(),
    );

Future<({String facingMode, String? deviceId, web.MediaStreamTrack? track})> switchWebCameraTrack({
  required web.MediaStream localStream,
  required String currentFacingMode,
  required String? currentDeviceId,
}) async {
  final nextFacing = currentFacingMode == 'user' ? 'environment' : 'user';
  final deviceIds = await listVideoInputDeviceIds();
  String? nextDeviceId;
  if (deviceIds.length > 1) {
    final idx = currentDeviceId == null ? -1 : deviceIds.indexOf(currentDeviceId);
    nextDeviceId = deviceIds[(idx + 1) % deviceIds.length];
  }
  var next = await acquireReplacementVideoTrack(nextFacing, deviceId: nextDeviceId);
  if (next == null && deviceIds.length > 1) {
    for (final old in localStream.getVideoTracks().toDart) {
      old.stop();
      localStream.removeTrack(old);
    }
    next = await acquireReplacementVideoTrack(nextFacing, deviceId: nextDeviceId);
  }
  if (next == null) {
    return (facingMode: currentFacingMode, deviceId: currentDeviceId, track: null);
  }
  for (final old in localStream.getVideoTracks().toDart) {
    if (old != next) {
      old.stop();
      localStream.removeTrack(old);
    }
  }
  localStream.addTrack(next);
  return (facingMode: nextFacing, deviceId: nextDeviceId ?? readTrackDeviceId(next), track: next);
}

web.MediaStream mergeRemoteTracksIntoStream(
  web.MediaStream? current,
  web.MediaStream? incomingStream,
  web.MediaStreamTrack? incomingTrack,
) {
  final dst = current ?? web.MediaStream();
  for (final t in [...?incomingStream?.getTracks().toDart, if (incomingTrack != null) incomingTrack]) {
    if (!dst.getTracks().toDart.contains(t)) {
      dst.addTrack(t);
    }
  }
  return dst;
}

void bindRemoteVideoTrackListeners(
  web.MediaStreamTrack? track,
  void Function(bool enabled) onCamState,
) {
  if (track == null || track.kind != 'video') return;
  if (track.enabled && !track.muted) onCamState(true);
  track.onunmute = ((web.Event _) => onCamState(true)).toJS;
  track.onended = ((web.Event _) => onCamState(false)).toJS;
}

void clearCallMediaElements({
  required web.MediaStream? localStream,
  required web.MediaStream? remoteStream,
  required web.HTMLVideoElement localVideo,
  required web.HTMLVideoElement remoteVideo,
  required web.HTMLAudioElement remoteAudio,
}) {
  stopMediaStream(localStream);
  stopMediaStream(remoteStream);
  for (final el in <web.HTMLMediaElement>[localVideo, remoteVideo, remoteAudio]) {
    attachStreamToElement(el, null);
  }
  applyLocalVideoVisualStyle(localVideo, mirrored: true, blurSigma: 0.0);
}

void renderLocalVideoPreview(
  web.HTMLVideoElement el,
  web.MediaStream? stream, {
  required String facingMode,
  required double blurSigma,
}) {
  applyLocalVideoVisualStyle(el, mirrored: facingMode == 'user', blurSigma: blurSigma);
  attachStreamToElement(el, stream, forceReplay: stream != null);
}

Future<({web.MediaStream? stream, bool multiCam})> acquireLocalPreviewMedia(String facingMode) async {
  final track = await acquireReplacementVideoTrack(facingMode);
  if (track == null) return (stream: null, multiCam: false);
  final stream = web.MediaStream()..addTrack(track);
  final multiCam = await detectMultipleCameras();
  return (stream: stream, multiCam: multiCam);
}

void setMediaStreamTracksEnabled(web.MediaStream? stream, {bool? audio, bool? video}) {
  if (stream == null) return;
  if (audio != null) {
    for (final t in stream.getAudioTracks().toDart) { t.enabled = audio; }
  }
  if (video != null) {
    for (final t in stream.getVideoTracks().toDart) { t.enabled = video; }
  }
}
