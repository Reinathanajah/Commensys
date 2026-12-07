import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/widgets.dart';
// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../app_error_logger.dart';
import 'call_rtc_web_dom.dart';
import 'call_rtc_web_livekit_views.dart';

/// Isolated LiveKit SFU Room bridge for Flutter Web:
/// - `allowMultiParty == false`: strictly 1-on-1 POV with Commenmin (Admin CAD Lego).
/// - `allowMultiParty == true`: multi-party Event Group Call (non-admin participants only).
class WebLiveKitBridge {
  JSObject? _room;
  String? _roomName;
  String? _targetPeerUserId;
  bool _connected = false;
  bool _connecting = false;
  bool _speakerOn = true;
  bool _allowRemoteVideo = true;
  bool _allowMultiParty = false;
  int _remoteCount = 1;
  final Map<String, web.HTMLAudioElement> _audioEls = <String, web.HTMLAudioElement>{};
  final LiveKitParticipantVideoRegistry _peerVideos = LiveKitParticipantVideoRegistry();
  web.HTMLVideoElement? _localVideoEl;
  web.HTMLVideoElement? _remoteVideoEl;
  void Function(bool hasRemoteVideo)? _onRemoteVideoChanged;
  VoidCallback? _onTrackReady;
  VoidCallback? _onParticipantsChanged;

  bool get isConnected => _connected && _room != null;
  String? get roomName => _roomName;
  int get remoteParticipantCount => _allowMultiParty ? _remoteCount : 1;
  bool isParticipantVideoEnabled(String userId) => _peerVideos.isVideoActive(userId);
  Widget buildParticipantVideoView(String userId, {Key? key}) => _peerVideos.buildView(userId, key: key);

  JSObject? _lkGlobal() {
    final win = web.window as JSObject;
    final raw = win.getProperty('LivekitClient'.toJS) ?? win.getProperty('LiveKit'.toJS);
    if (raw == null || raw.isUndefinedOrNull) return null;
    return raw as JSObject;
  }

  Future<void> _reconcileAlreadyJoined({required bool allowRemoteVideo, required bool wantVideo}) async {
    if (!_connected) return;
    if (!allowRemoteVideo) {
      await setCamEnabled(false);
      if (_remoteVideoEl != null) attachStreamToElement(_remoteVideoEl!, null);
      _onRemoteVideoChanged?.call(false);
      return;
    }
    if (wantVideo) await setCamEnabled(true);
    if (_room != null) _syncRemoteParticipantState(_room!);
  }

  Future<void> _enableLocalMedia(JSObject room, {required bool muted, required bool wantVideo}) async {
    final lp = room.getProperty('localParticipant'.toJS) as JSObject?;
    if (lp == null || lp.isUndefinedOrNull) return;
    await (lp.callMethod('setMicrophoneEnabled'.toJS, (!muted).toJS) as JSPromise<JSAny?>)
        .toDart.catchError((Object err) { ignoreExpectedCleanup('calls.lk_mic', err); return null; });
    if (!wantVideo) return;
    await (lp.callMethod('setCameraEnabled'.toJS, true.toJS) as JSPromise<JSAny?>)
        .toDart.catchError((Object err) { ignoreExpectedCleanup('calls.lk_cam', err); return null; });
    _syncLocalCameraPreview(lp);
  }

  Future<bool> join({
    required String url,
    required String token,
    required String roomName,
    String? targetPeerUserId,
    bool allowMultiParty = false,
    required bool muted,
    required bool wantVideo,
    required bool allowRemoteVideo,
    required bool speakerOn,
    web.HTMLVideoElement? localVideo,
    required web.HTMLVideoElement remoteVideo,
    required void Function(bool hasRemoteVideo) onRemoteVideoChanged,
    required VoidCallback onTrackReady,
    VoidCallback? onParticipantsChanged,
  }) async {
    if (url.isEmpty || token.isEmpty) return false;
    _allowRemoteVideo = allowRemoteVideo;
    _allowMultiParty = allowMultiParty;
    _onParticipantsChanged = onParticipantsChanged;
    if (targetPeerUserId != null && targetPeerUserId.isNotEmpty) _targetPeerUserId = targetPeerUserId;
    if (localVideo != null) _localVideoEl = localVideo;
    if ((_connected || _connecting) && _roomName == roomName) {
      await _reconcileAlreadyJoined(allowRemoteVideo: allowRemoteVideo, wantVideo: wantVideo);
      return true;
    }
    await leave();
    final lk = _lkGlobal();
    final roomCtor = lk?.getProperty('Room'.toJS);
    if (lk == null || roomCtor == null || roomCtor.isUndefinedOrNull) return false;

    _localVideoEl = localVideo;
    _remoteVideoEl = remoteVideo;
    _onRemoteVideoChanged = onRemoteVideoChanged;
    _onTrackReady = onTrackReady;
    _onParticipantsChanged = onParticipantsChanged;
    _speakerOn = speakerOn;
    _allowRemoteVideo = allowRemoteVideo;
    _allowMultiParty = allowMultiParty;
    _connecting = true;
    _roomName = roomName;

    try {
      final room = (roomCtor as JSFunction).callAsConstructor<JSObject>(
        <String, Object>{'adaptiveStream': true, 'dynacast': true}.jsify()!,
      );
      _room = room;
      _bindRoomEvents(room, lk);

      await (room.callMethod('connect'.toJS, url.toJS, token.toJS) as JSPromise<JSAny?>).toDart;
      _connected = true;
      _connecting = false;
      _syncRemoteParticipantState(room);
      await _enableLocalMedia(room, muted: muted, wantVideo: wantVideo);
      return true;
    } on Object catch (err, st) {
      recordHandledError('calls.lk_join', err, st);
      await leave();
      return false;
    }
  }

  void _bindRoomEvents(JSObject room, JSObject lk) {
    final evObj = lk.getProperty('RoomEvent'.toJS) as JSObject?;
    String evName(String key, String fallback) =>
        evObj?.getProperty(key.toJS).dartify()?.toString() ?? fallback;

    void onUpdate([JSAny? _, JSAny? __, JSAny? ___]) => _syncRemoteParticipantState(room);

    room.callMethod('on'.toJS, evName('TrackSubscribed', 'trackSubscribed').toJS, onUpdate.toJS);
    room.callMethod('on'.toJS, evName('TrackUnsubscribed', 'trackUnsubscribed').toJS, onUpdate.toJS);
    room.callMethod('on'.toJS, evName('TrackMuted', 'trackMuted').toJS, onUpdate.toJS);
    room.callMethod('on'.toJS, evName('TrackUnmuted', 'trackUnmuted').toJS, onUpdate.toJS);
    room.callMethod('on'.toJS, evName('ParticipantConnected', 'participantConnected').toJS, onUpdate.toJS);
    room.callMethod('on'.toJS, evName('ParticipantDisconnected', 'participantDisconnected').toJS, onUpdate.toJS);
    room.callMethod('on'.toJS, evName('Reconnected', 'reconnected').toJS, onUpdate.toJS);
    room.callMethod(
      'on'.toJS,
      evName('Disconnected', 'disconnected').toJS,
      ((JSAny? _) {
        _connected = false;
      }).toJS,
    );
  }

  List<JSAny> _mapValues(JSObject mapObj) {
    final arrayObj = ((web.window as JSObject).getProperty('Array'.toJS) as JSObject)
        .callMethod('from'.toJS, mapObj.callMethod('values'.toJS)) as JSArray<JSAny>;
    return arrayObj.toDart;
  }

  web.MediaStreamTrack? _extractParticipantTracks(String identity, JSObject participant) {
    final pubsMap = participant.getProperty('trackPublications'.toJS) as JSObject?;
    if (pubsMap == null || pubsMap.isUndefinedOrNull) return null;
    final audioStream = web.MediaStream();
    var hasAudio = false;
    web.MediaStreamTrack? videoTrack;
    for (final rawPub in _mapValues(pubsMap)) {
      final pub = rawPub as JSObject;
      final trackObj = pub.getProperty('track'.toJS) as JSObject?;
      final rawMedia = (trackObj == null || trackObj.isUndefinedOrNull) ? null : trackObj.getProperty('mediaStreamTrack'.toJS);
      if (rawMedia == null || rawMedia.isUndefinedOrNull) continue;
      final mediaTrack = rawMedia as web.MediaStreamTrack;
      if (mediaTrack.readyState == 'ended') continue;
      if (mediaTrack.kind == 'audio') {
        audioStream.addTrack(mediaTrack);
        hasAudio = true;
      } else if (mediaTrack.kind == 'video' && pub.getProperty('isMuted'.toJS).dartify() != true) {
        videoTrack ??= mediaTrack;
      }
    }
    if (hasAudio) _attachRemoteAudio(identity, audioStream);
    return videoTrack;
  }

  bool _isAdminParticipant(String identity, JSObject participant) {
    if (identity.startsWith('usr_adm')) return true;
    final name = participant.getProperty('name'.toJS).dartify()?.toString().trim() ?? '';
    if (name == 'Commenmin') return true;
    final meta = participant.getProperty('metadata'.toJS).dartify()?.toString() ?? '';
    return meta.contains('"role":"admin"') || meta.contains('"role": "admin"');
  }

  bool _isAllowedRemotePeer(String identity, JSObject participant) {
    final isAdmin = _isAdminParticipant(identity, participant);
    if (_allowMultiParty) return !isAdmin;
    return isAdmin || (_targetPeerUserId != null && _targetPeerUserId!.isNotEmpty && identity == _targetPeerUserId);
  }

  void _syncRemoteParticipantState(JSObject room) {
    guardCallWebDom('calls.lk_sync_remote', () {
      final remotesMap = room.getProperty('remoteParticipants'.toJS) as JSObject?;
      if (remotesMap == null || remotesMap.isUndefinedOrNull) return;
      final participants = _mapValues(remotesMap);
      final activeIds = <String>{};
      web.MediaStreamTrack? primaryVideoTrack;

      for (final rawP in participants) {
        final p = rawP as JSObject;
        final identity = p.getProperty('identity'.toJS).dartify()?.toString() ?? '';
        if (identity.isEmpty || !_isAllowedRemotePeer(identity, p)) continue;
        activeIds.add(identity);
        final vTrack = _extractParticipantTracks(identity, p);
        if (_allowMultiParty) {
          _peerVideos.attachTrack(identity, vTrack, allowVideo: _allowRemoteVideo);
        }
        if (vTrack != null) primaryVideoTrack ??= vTrack;
      }

      for (final stale in _audioEls.keys.where((k) => !activeIds.contains(k)).toList()) {
        _audioEls.remove(stale)?.remove();
      }
      if (_allowMultiParty) {
        _peerVideos.pruneInactive(activeIds);
        _remoteCount = activeIds.length;
      } else {
        _remoteCount = 1;
      }
      final rv = _remoteVideoEl;
      if (rv != null) {
        final showTrack = _allowRemoteVideo ? primaryVideoTrack : null;
        attachStreamToElement(rv, showTrack != null ? (web.MediaStream()..addTrack(showTrack)) : null, forceReplay: showTrack != null);
        _onRemoteVideoChanged?.call(showTrack != null);
      }
      _onTrackReady?.call();
      _onParticipantsChanged?.call();
    });
  }

  void _attachRemoteAudio(String identity, web.MediaStream stream) {
    var el = _audioEls[identity];
    if (el == null) {
      el = web.document.createElement('audio') as web.HTMLAudioElement
        ..autoplay = true
        ..style.display = 'none'
        ..setAttribute('playsinline', 'true')
        ..setAttribute('data-lk-audio-for', identity);
      web.document.body?.appendChild(el);
      _audioEls[identity] = el;
    }
    el.muted = !_speakerOn;
    el.volume = _speakerOn ? 1.0 : 0.0;
    attachStreamToElement(el, stream);
  }

  Future<void> setMicMuted(bool muted) async {
    final lp = _room?.getProperty('localParticipant'.toJS) as JSObject?;
    if (lp == null || lp.isUndefinedOrNull) return;
    await (lp.callMethod('setMicrophoneEnabled'.toJS, (!muted).toJS) as JSPromise<JSAny?>)
        .toDart
        .catchError((Object err) {
      ignoreExpectedCleanup('calls.lk_mute', err);
      return null;
    });
  }

  void _syncLocalCameraPreview(JSObject lp) {
    final lv = _localVideoEl;
    if (lv == null) return;
    guardCallWebDom('calls.lk_local_pip', () {
      final pubs = lp.getProperty('videoTrackPublications'.toJS) as JSObject?;
      if (pubs == null || pubs.isUndefinedOrNull) return;
      for (final rawPub in _mapValues(pubs)) {
        final trackObj = (rawPub as JSObject).getProperty('track'.toJS) as JSObject?;
        final rawMedia = (trackObj == null || trackObj.isUndefinedOrNull) ? null : trackObj.getProperty('mediaStreamTrack'.toJS);
        if (rawMedia != null && !rawMedia.isUndefinedOrNull) {
          final mt = rawMedia as web.MediaStreamTrack;
          if (mt.readyState == 'live') {
            attachStreamToElement(lv, web.MediaStream()..addTrack(mt), forceReplay: true);
            return;
          }
        }
      }
    });
  }

  Future<bool> setCamEnabled(bool enabled) async {
    final lp = _room?.getProperty('localParticipant'.toJS) as JSObject?;
    if (lp == null || lp.isUndefinedOrNull) return false;
    try {
      await (lp.callMethod('setCameraEnabled'.toJS, enabled.toJS) as JSPromise<JSAny?>).toDart;
      if (enabled) {
        _syncLocalCameraPreview(lp);
      } else if (_localVideoEl != null) {
        attachStreamToElement(_localVideoEl!, null);
      }
      return enabled;
    } on Object catch (err) {
      ignoreExpectedCleanup('calls.lk_cam_toggle', err);
      return false;
    }
  }

  void setAllowRemoteVideo(bool allow) {
    _allowRemoteVideo = allow;
    if (!allow && _remoteVideoEl != null) {
      attachStreamToElement(_remoteVideoEl!, null);
      _onRemoteVideoChanged?.call(false);
    } else if (allow && _room != null) {
      _syncRemoteParticipantState(_room!);
    }
  }

  void setSpeakerOn(bool enabled) {
    _speakerOn = enabled;
    for (final el in _audioEls.values) {
      el.muted = !enabled;
      el.volume = enabled ? 1.0 : 0.0;
    }
  }

  Future<void> leave() async {
    _connected = false;
    _connecting = false;
    _allowMultiParty = false;
    _remoteCount = 1;
    _roomName = null;
    _targetPeerUserId = null;
    final room = _room;
    _room = null;
    _peerVideos.clearAll();
    for (final el in _audioEls.values) {
      attachStreamToElement(el, null);
      el.remove();
    }
    _audioEls.clear();
    if (room != null) {
      try {
        await (room.callMethod('disconnect'.toJS) as JSPromise<JSAny?>).toDart;
      } on Object catch (err) {
        ignoreExpectedCleanup('calls.lk_leave', err);
      }
    }
  }
}

