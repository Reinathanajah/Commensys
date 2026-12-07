import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../app_error_logger.dart';
import 'call_rtc_engine.dart';
import 'call_rtc_web_dom.dart';

/// Low-level browser RTCPeerConnection + RTCDataChannel + pending ICE buffer wrapper.
class WebRtcPeerWrapper {
  final List<Map<String, dynamic>> _pendingIce = <Map<String, dynamic>>[];
  JSObject? _pc;
  JSObject? _dc;
  bool _hasRemoteDesc = false;

  JSObject? get peerConnection => _pc;

  void open({
    required List<Map<String, dynamic>> iceServers,
    required CallIceCallback onIce,
    required CallStateCallback onState,
    required void Function(web.MediaStream? remoteStream, web.MediaStreamTrack? track) onRemoteTrack,
    required CallBooleanCallback onRemoteCam,
    required VoidCallback onRemoteHangup,
    void Function(Map<String, dynamic> sdp)? onRenegotiateOffer,
    void Function(Map<String, dynamic> sdp)? onRenegotiateAnswer,
    void Function(Map<String, dynamic> payload)? onMediaMode,
  }) {
    close(clearPendingIce: false);
    final ctor = (web.window as JSObject).getProperty('RTCPeerConnection'.toJS) as JSFunction, cleanIce = normalizeCallIceServers(iceServers);
    final pc = guardCallWebDom('calls.web_pc_ice', () => ctor.callAsConstructor<JSObject>(<String, Object>{'iceServers': cleanIce}.jsify()!)) ??
        ctor.callAsConstructor<JSObject>(<String, Object>{'iceServers': const [{'urls': 'stun:stun.l.google.com:19302'}]}.jsify()!);
    _pc = pc;
    _hasRemoteDesc = false;

    pc.setProperty('onicecandidate'.toJS, ((JSObject ev) {
      final cand = ev.getProperty('candidate'.toJS);
      if (cand == null || cand.isUndefinedOrNull) return;
      final obj = cand as JSObject;
      onIce({
        'candidate': obj.getProperty('candidate'.toJS).dartify()?.toString() ?? '',
        'sdpMid': obj.getProperty('sdpMid'.toJS).dartify(),
        'sdpMLineIndex': (obj.getProperty('sdpMLineIndex'.toJS) as JSNumber?)?.toDartInt,
      });
    }).toJS);

    pc.setProperty('onconnectionstatechange'.toJS, ((JSAny _) {
      final st = pc.getProperty('connectionState'.toJS).dartify()?.toString() ?? '';
      if (st.isNotEmpty) onState(st);
    }).toJS);

    pc.setProperty('ontrack'.toJS, ((JSObject ev) {
      final streams = ev.getProperty('streams'.toJS) as JSArray<JSAny>?;
      final streamList = streams?.toDart ?? const [];
      final track = ev.getProperty('track'.toJS);
      onRemoteTrack(
        streamList.isNotEmpty ? streamList.first as web.MediaStream : null,
        (track != null && !track.isUndefinedOrNull) ? track as web.MediaStreamTrack : null,
      );
    }).toJS);

    pc.setProperty('ondatachannel'.toJS, ((JSObject ev) {
      final ch = ev.getProperty('channel'.toJS) as JSObject?;
      if (ch != null) _attachDc(ch, onRemoteCam, onRemoteHangup, onRenegotiateOffer, onRenegotiateAnswer, onMediaMode);
    }).toJS);
  }

  void _attachDc(
    JSObject ch,
    CallBooleanCallback onRemoteCam,
    VoidCallback onRemoteHangup, [
    void Function(Map<String, dynamic> sdp)? onRenegotiateOffer,
    void Function(Map<String, dynamic> sdp)? onRenegotiateAnswer,
    void Function(Map<String, dynamic> payload)? onMediaMode,
  ]) {
    _dc = ch;
    ch.setProperty('onmessage'.toJS, ((JSObject ev) => guardCallWebDom('calls.web_dc_msg', () {
      final msg = jsonDecode(ev.getProperty('data'.toJS).dartify()?.toString() ?? '{}');
      if (msg is! Map) return;
      if (msg['type'] == 'cam_state') {
        onRemoteCam(msg['enabled'] == true);
      } else if (msg['type'] == 'hangup') {
        onRemoteHangup();
      } else if (msg['type'] == 'renegotiate_offer' && msg['sdp'] is Map) {
        onRenegotiateOffer?.call(Map<String, dynamic>.from(msg['sdp'] as Map));
      } else if (msg['type'] == 'renegotiate_answer' && msg['sdp'] is Map) {
        onRenegotiateAnswer?.call(Map<String, dynamic>.from(msg['sdp'] as Map));
      } else if (msg['type'] == 'media_mode') {
        onMediaMode?.call(Map<String, dynamic>.from(msg));
      }
    })).toJS);
  }

  void addStreamTracks(web.MediaStream stream) {
    final pc = _pc;
    if (pc == null) return;
    for (final t in stream.getTracks().toDart) { pc.callMethod('addTrack'.toJS, t, stream); }
  }

  void addVideoRecvOnlyTransceiver() =>
      guardCallWebDom('calls.web_transceiver', () => _pc?.callMethod('addTransceiver'.toJS, 'video'.toJS, <String, Object>{'direction': 'recvonly'}.jsify()!));

  bool replaceVideoTrack(web.MediaStreamTrack track, {web.MediaStream? stream}) {
    return guardCallWebDom<bool>('calls.web_replace_video_track', () {
          final senders = (_pc?.callMethod('getSenders'.toJS) as JSArray<JSAny>?)?.toDart ?? const [];
          var replaced = false;
          for (final s in senders) {
            final obj = s as JSObject;
            final rawTrack = obj.getProperty('track'.toJS);
            if (rawTrack == null || rawTrack.isUndefinedOrNull) continue;
            final t = rawTrack as web.MediaStreamTrack;
            if (t.kind == 'video') {
              obj.callMethod('replaceTrack'.toJS, track);
              if (stream != null) obj.callMethod('setStreams'.toJS, stream);
              replaced = true;
            }
          }
          if (replaced) return true;
          final transceivers = (_pc?.callMethod('getTransceivers'.toJS) as JSArray<JSAny>?)?.toDart ?? const [];
          for (final tr in transceivers) {
            final trObj = tr as JSObject;
            final receiver = trObj.getProperty('receiver'.toJS) as JSObject?;
            final rTrack = receiver?.getProperty('track'.toJS);
            if (rTrack == null || rTrack.isUndefinedOrNull) continue;
            if ((rTrack as web.MediaStreamTrack).kind != 'video') continue;
            final sender = trObj.getProperty('sender'.toJS) as JSObject?;
            if (sender == null || sender.isUndefinedOrNull) continue;
            trObj.setProperty('direction'.toJS, 'sendrecv'.toJS);
            sender.callMethod('replaceTrack'.toJS, track);
            if (stream != null) sender.callMethod('setStreams'.toJS, stream);
            replaced = true;
          }
          return replaced;
        }) ??
        false;
  }

  void attachOrReplaceVideoTrack(web.MediaStreamTrack track, web.MediaStream stream) {
    if (!replaceVideoTrack(track, stream: stream)) {
      guardCallWebDom('calls.web_add_video_track', () => _pc?.callMethod('addTrack'.toJS, track, stream));
    }
  }

  bool reattachVideoIfPresent(web.MediaStream? stream) {
    if (stream == null) return false;
    final tracks = collectLiveVideoTracks(stream);
    if (tracks.isEmpty) return false;
    attachOrReplaceVideoTrack(tracks.first, stream);
    return true;
  }

  void sendCamState(bool enabled) => sendJson({
    'type': 'cam_state',
    'enabled': enabled,
    'seq': DateTime.now().millisecondsSinceEpoch,
  });

  void setAudioSendersMuted(bool muted) {
    guardCallWebDom('calls.web_mute_senders', () {
      final senders = (_pc?.callMethod('getSenders'.toJS) as JSArray<JSAny>?)?.toDart ?? const [];
      for (final s in senders) {
        final rawTrack = (s as JSObject).getProperty('track'.toJS);
        if (rawTrack == null || rawTrack.isUndefinedOrNull) continue;
        final t = rawTrack as web.MediaStreamTrack;
        if (t.kind == 'audio') t.enabled = !muted;
      }
    });
  }

  Future<Map<String, dynamic>> createOffer(
    CallBooleanCallback onRemoteCam,
    VoidCallback onRemoteHangup, {
    void Function(Map<String, dynamic> sdp)? onRenegotiateOffer,
    void Function(Map<String, dynamic> sdp)? onRenegotiateAnswer,
    void Function(Map<String, dynamic> payload)? onMediaMode,
  }) async {
    final pc = _pc!;
    final ch = pc.callMethod('createDataChannel'.toJS, 'commensys-call'.toJS, <String, Object>{'ordered': true}.jsify()!) as JSObject;
    _attachDc(ch, onRemoteCam, onRemoteHangup, onRenegotiateOffer, onRenegotiateAnswer, onMediaMode);
    final offer = await (pc.callMethod('createOffer'.toJS) as JSPromise<JSObject>).toDart;
    await (pc.callMethod('setLocalDescription'.toJS, offer) as JSPromise<JSAny?>).toDart;
    return {'type': offer.getProperty('type'.toJS).dartify()?.toString() ?? 'offer', 'sdp': offer.getProperty('sdp'.toJS).dartify()?.toString() ?? ''};
  }

  Future<Map<String, dynamic>?> createRenegotiateOffer() async {
    final pc = _pc;
    if (pc == null) return null;
    final state = pc.getProperty('signalingState'.toJS).dartify()?.toString() ?? 'stable';
    if (state != 'stable') {
      await (pc.callMethod('setLocalDescription'.toJS, <String, Object>{'type': 'rollback'}.jsify()!) as JSPromise<JSAny?>)
          .toDart
          .catchError((Object _) => null);
    }
    final offer = await (pc.callMethod('createOffer'.toJS) as JSPromise<JSObject>).toDart;
    await (pc.callMethod('setLocalDescription'.toJS, offer) as JSPromise<JSAny?>).toDart;
    return {'type': offer.getProperty('type'.toJS).dartify()?.toString() ?? 'offer', 'sdp': offer.getProperty('sdp'.toJS).dartify()?.toString() ?? ''};
  }

  Future<Map<String, dynamic>> acceptRenegotiateOffer(
    Map<String, dynamic> sdp, {
    VoidCallback? onBeforeAnswer,
  }) async {
    final pc = _pc;
    if (pc == null) return {'type': 'answer', 'sdp': ''};
    final state = pc.getProperty('signalingState'.toJS).dartify()?.toString() ?? 'stable';
    if (state != 'stable') {
      await (pc.callMethod('setLocalDescription'.toJS, <String, Object>{'type': 'rollback'}.jsify()!) as JSPromise<JSAny?>)
          .toDart
          .catchError((Object _) => null);
    }
    return acceptOffer(sdp, onBeforeAnswer: onBeforeAnswer);
  }

  Future<void> setRenegotiateAnswer(Map<String, dynamic> sdp) async {
    final pc = _pc;
    if (pc == null) return;
    final state = pc.getProperty('signalingState'.toJS).dartify()?.toString() ?? '';
    if (state == 'have-local-offer' || state.isEmpty) {
      await setAnswer(sdp);
    }
  }

  Future<Map<String, dynamic>> acceptOffer(
    Map<String, dynamic> sdp, {
    VoidCallback? onBeforeAnswer,
  }) async {
    final pc = _pc!;
    await (pc.callMethod('setRemoteDescription'.toJS, sdp.jsify()!) as JSPromise<JSAny?>).toDart;
    _hasRemoteDesc = true;
    await _flushIce();
    // Attach callee tracks after setRemoteDescription so Unified Plan reuses remote offer transceivers in exact m-line order.
    onBeforeAnswer?.call();
    final ans = await (pc.callMethod('createAnswer'.toJS) as JSPromise<JSObject>).toDart;
    await (pc.callMethod('setLocalDescription'.toJS, ans) as JSPromise<JSAny?>).toDart;
    return {'type': ans.getProperty('type'.toJS).dartify()?.toString() ?? 'answer', 'sdp': ans.getProperty('sdp'.toJS).dartify()?.toString() ?? ''};
  }

  Future<void> setAnswer(Map<String, dynamic> sdp) async {
    final pc = _pc;
    if (pc == null) return;
    final state = pc.getProperty('signalingState'.toJS).dartify()?.toString() ?? '';
    if (state != 'have-local-offer') return;
    await (pc.callMethod('setRemoteDescription'.toJS, sdp.jsify()!) as JSPromise<JSAny?>).toDart;
    _hasRemoteDesc = true;
    await _flushIce();
  }

  Future<void> addIce(Map<String, dynamic> cand) async {
    if (_pc == null || !_hasRemoteDesc) { _pendingIce.add(cand); return; }
    try { await (_pc!.callMethod('addIceCandidate'.toJS, cand.jsify()!) as JSPromise<JSAny?>).toDart; }
    on web.DOMException catch (err) { ignoreExpectedCleanup('calls.web_add_ice', err); }
    on Exception catch (err) { ignoreExpectedCleanup('calls.web_add_ice', err); }
  }

  Future<void> _flushIce() async {
    final items = List<Map<String, dynamic>>.from(_pendingIce);
    _pendingIce.clear();
    for (final c in items) { await addIce(c); }
  }

  void sendJson(Map<String, dynamic> data) =>
      guardCallWebDom('calls.web_dc_send', () => _dc?.callMethod('send'.toJS, jsonEncode(data).toJS));

  void close({bool clearPendingIce = true}) {
    sendJson({'type': 'hangup'});
    guardCallWebDom('calls.web_pc_close', () { _dc?.callMethod('close'.toJS); _pc?.callMethod('close'.toJS); });
    _dc = null; _pc = null; _hasRemoteDesc = false; if (clearPendingIce) _pendingIce.clear();
  }
}
