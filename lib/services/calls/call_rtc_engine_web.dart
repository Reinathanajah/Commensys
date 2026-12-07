import 'dart:js_interop';

import 'package:flutter/widgets.dart';
// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import 'call_models.dart';
import 'call_rtc_engine.dart';
import 'call_rtc_web_audio.dart';
import 'call_rtc_web_dom.dart';
import 'call_rtc_web_livekit.dart';
import 'call_rtc_web_livekit_views.dart';
import 'call_rtc_web_peer.dart';

CallRtcEngine createCallRtcEngine() => WebCallRtcEngine();

/// WebRTC P2P + LiveKit SFU engine backed by browser media devices & Web Audio.
class WebCallRtcEngine implements CallRtcEngine {
  static int _viewSeq = 0;

  final int _seq = ++_viewSeq;
  late final String _localViewType = 'commensys-call-local-$_seq';
  late final String _remoteViewType = 'commensys-call-remote-$_seq';
  late final web.HTMLVideoElement _localVideo = web.document.createElement('video') as web.HTMLVideoElement;
  late final web.HTMLVideoElement _remoteVideo = web.document.createElement('video') as web.HTMLVideoElement;
  late final web.HTMLAudioElement _remoteAudio = web.document.createElement('audio') as web.HTMLAudioElement;
  final CallWebAudioAndAlert _audio = CallWebAudioAndAlert();
  final WebRtcPeerWrapper _peer = WebRtcPeerWrapper();
  final WebLiveKitBridge _livekit = WebLiveKitBridge();

  web.MediaStream? _localStream, _remoteStream;
  String _facingMode = 'user';
  String? _activeVideoDeviceId;
  bool _muted = false, _camEnabled = false, _speakerOn = true, _multiCam = false, _remoteCam = false, _previewingLocalVideo = false;
  double _localVideoBlurSigma = 0.0;
  bool _registered = false, _wakeBound = false, _calleeTracksPending = false, _hasPublishedVideo = false;

  @override bool get isSupported => true;
  @override bool get isMuted => _muted;
  @override bool get isCamEnabled => _camEnabled;
  @override bool get isSpeakerOn => _speakerOn;
  @override bool get hasMultipleCameras => _multiCam;
  @override bool get isRemoteCamEnabled => _remoteCam;
  @override bool get isFrontCamera => _facingMode == 'user';
  @override bool get isPreviewingLocalVideo => _previewingLocalVideo;
  @override bool get hasPublishedVideoTrack => _hasPublishedVideo || _livekit.isConnected;
  @override bool get isInLiveKitRoom => _livekit.isConnected;
  @override int get remoteParticipantCount => _livekit.isConnected ? _livekit.remoteParticipantCount : 1;
  @override double get localVideoBlurSigma => _localVideoBlurSigma;

  @override CallIceCallback? onLocalIceCandidate;
  @override CallStateCallback? onConnectionStateChanged;
  @override CallBooleanCallback? onRemoteCamChanged;
  @override VoidCallback? onRemoteHangup;
  @override VoidCallback? onRemoteTrackReady;
  @override VoidCallback? onLiveKitParticipantsChanged;
  @override VoidCallback? onForegroundWake;
  String? _savedPageTitle;
  @override void Function(Map<String, dynamic> sdp)? onDcRenegotiateOffer;
  @override void Function(Map<String, dynamic> sdp)? onDcRenegotiateAnswer;
  @override void Function(Map<String, dynamic> payload)? onDcMediaMode;

  void _ensureInit() {
    if (!_registered) {
      _registered = true;
      _remoteAudio..autoplay = true..style.display = 'none'..setAttribute('playsinline', 'true');
      web.document.body?.appendChild(_remoteAudio);
      registerCallHtmlElementFactories(localViewType: _localViewType, remoteViewType: _remoteViewType, localVideo: _localVideo, remoteVideo: _remoteVideo);
    }
    if (!_wakeBound) { _wakeBound = true; bindWebForegroundWake(() => onForegroundWake?.call()); }
  }

  void _attachRemoteP2pElements() {
    attachStreamToElement(_remoteVideo, _remoteStream, forceReplay: true);
    _remoteAudio.muted = !_speakerOn;
    _remoteAudio.volume = _speakerOn ? 1.0 : 0.0;
    attachStreamToElement(_remoteAudio, _remoteStream);
  }

  @override
  Future<void> initialize({required List<Map<String, dynamic>> iceServers}) async {
    await _resetMediaAndPeer(clearPendingIce: false);
    _ensureInit();
    _peer.open(
      iceServers: iceServers,
      onIce: (c) => onLocalIceCandidate?.call(c),
      onState: (s) { if (!_livekit.isConnected) onConnectionStateChanged?.call(s); },
      onRemoteTrack: (stream, track) {
        _remoteStream = mergeRemoteTracksIntoStream(_remoteStream, stream, track);
        if (!_livekit.isConnected) _attachRemoteP2pElements();
        bindRemoteVideoTrackListeners(track, notifyRemoteCamState);
        onRemoteTrackReady?.call();
      },
      onRemoteCam: notifyRemoteCamState, onRemoteHangup: () => onRemoteHangup?.call(),
      onRenegotiateOffer: (sdp) => onDcRenegotiateOffer?.call(sdp),
      onRenegotiateAnswer: (sdp) => onDcRenegotiateAnswer?.call(sdp),
      onMediaMode: (p) => onDcMediaMode?.call(p),
    );
  }

  @override
  Future<bool> startLocalVideoPreview() async {
    _ensureInit();
    if (_previewingLocalVideo && _collectLiveVideoTracks().isNotEmpty) {
      setLocalVideoBlur(4.0);
      attachStreamToElement(_localVideo, _localStream, forceReplay: true);
      return true;
    }
    _facingMode = 'user';
    final acquired = await acquireLocalPreviewMedia(_facingMode);
    if (acquired.stream == null) return false;
    stopMediaStream(_localStream);
    _localStream = acquired.stream;
    _camEnabled = _previewingLocalVideo = true;
    _multiCam = acquired.multiCam;
    _localVideoBlurSigma = 4.0;
    renderLocalVideoPreview(_localVideo, _localStream, facingMode: _facingMode, blurSigma: _localVideoBlurSigma);
    return true;
  }

  @override
  Future<bool> acquireMedia({required bool wantVideo, bool isCallee = false}) async {
    final res = await acquireCallMediaStream(wantVideo: wantVideo, facingMode: _facingMode);
    if (res.stream == null) return false;
    _previewingLocalVideo = false;
    _localStream = res.stream;
    _camEnabled = _hasPublishedVideo = res.hasVideo;
    _multiCam = res.hasMultipleCameras;
    setMediaStreamTracksEnabled(_localStream, audio: !_muted);
    final vTracks = _localStream!.getVideoTracks().toDart;
    _activeVideoDeviceId = vTracks.isEmpty ? null : readTrackDeviceId(vTracks.first);
    setLocalVideoBlur(0.0);
    attachStreamToElement(_localVideo, res.hasVideo ? _localStream : null, forceReplay: res.hasVideo);
    _calleeTracksPending = isCallee;
    if (!isCallee) _peer.addStreamTracks(_localStream!);
    if (wantVideo && !res.hasVideo && !isCallee) _peer.addVideoRecvOnlyTransceiver();
    return true;
  }

  @override
  Future<Map<String, dynamic>> createOffer() => _peer.createOffer(
        notifyRemoteCamState, () => onRemoteHangup?.call(),
        onRenegotiateOffer: (sdp) => onDcRenegotiateOffer?.call(sdp),
        onRenegotiateAnswer: (sdp) => onDcRenegotiateAnswer?.call(sdp),
        onMediaMode: (p) => onDcMediaMode?.call(p),
      );
  void _attachPendingCalleeTracks() {
    if (!_calleeTracksPending || _localStream == null) return;
    _calleeTracksPending = false;
    _peer.addStreamTracks(_localStream!);
  }
  @override Future<Map<String, dynamic>> handleOfferAndCreateAnswer(Map<String, dynamic> sdp) => _peer.acceptOffer(sdp, onBeforeAnswer: _attachPendingCalleeTracks);
  @override Future<void> handleAnswer(Map<String, dynamic> sdp) => _peer.setAnswer(sdp);
  @override Future<void> addIceCandidate(Map<String, dynamic> c) => _peer.addIce(c);

  Future<List<web.MediaStreamTrack>> _ensureLocalVideoTracks() async {
    var tracks = _collectLiveVideoTracks();
    if (tracks.isNotEmpty || _localStream == null) return tracks;
    final nt = await acquireReplacementVideoTrack(_facingMode, deviceId: _activeVideoDeviceId) ??
        await acquireReplacementVideoTrack(_facingMode);
    if (nt == null) return const [];
    _localStream!.addTrack(nt);
    _peer.attachOrReplaceVideoTrack(nt, _localStream!);
    return _collectLiveVideoTracks();
  }

  @override
  Future<Map<String, dynamic>?> upgradeToVideo() async {
    if (_livekit.isConnected) {
      await setCamEnabled(true);
      return null;
    }
    if (_localStream == null) return null;
    final tracks = await _ensureLocalVideoTracks();
    for (final t in tracks) { t.enabled = true; }
    _camEnabled = _hasPublishedVideo = tracks.isNotEmpty;
    if (_camEnabled) {
      renderLocalVideoPreview(_localVideo, _localStream, facingMode: _facingMode, blurSigma: _localVideoBlurSigma);
    }
    final offer = await _peer.createRenegotiateOffer();
    if (offer != null) _peer.sendJson({'type': 'renegotiate_offer', 'sdp': offer, 'mediaType': 'video'});
    _peer.sendCamState(_camEnabled);
    return offer;
  }

  @override
  Future<Map<String, dynamic>> handleRenegotiateOffer(Map<String, dynamic> sdp) async {
    final ans = await _peer.acceptRenegotiateOffer(sdp, onBeforeAnswer: _reattachLocalVideoIfEnabled);
    _peer.sendJson({'type': 'renegotiate_answer', 'sdp': ans, 'mediaType': 'video'});
    return ans;
  }

  void _reattachLocalVideoIfEnabled() {
    if (_camEnabled && _peer.reattachVideoIfPresent(_localStream)) {
      _hasPublishedVideo = true;
    }
  }

  @override
  Future<void> handleRenegotiateAnswer(Map<String, dynamic> sdp) => _peer.setRenegotiateAnswer(sdp);

  void _setP2pPausedForLiveKit(bool paused) {
    _remoteAudio.muted = paused || !_speakerOn;
    setMediaStreamTracksEnabled(_localStream, audio: !paused && !_muted, video: !paused && _camEnabled);
  }

  @override
  Future<void> downgradeToVoice() async {
    _camEnabled = _remoteCam = _hasPublishedVideo = false;
    for (final t in _collectLiveVideoTracks()) { t.enabled = false; }
    attachStreamToElement(_localVideo, null);
    attachStreamToElement(_remoteVideo, null);
    if (_livekit.isConnected) {
      _livekit.setAllowRemoteVideo(false);
      await _livekit.setCamEnabled(false);
    }
    _peer.sendCamState(false);
    onRemoteCamChanged?.call(false);
  }

  @override
  Future<bool> joinLiveKitRoom({
    required String url, required String token, required String roomName,
    String? targetPeerUserId, bool allowMultiParty = false, required bool wantVideo, bool autoEnableCamera = false,
  }) async {
    _ensureInit();
    final enableCam = wantVideo && (autoEnableCamera || _camEnabled);
    final joined = await _livekit.join(
      url: url, token: token, roomName: roomName, targetPeerUserId: targetPeerUserId, allowMultiParty: allowMultiParty,
      muted: _muted, wantVideo: enableCam, allowRemoteVideo: wantVideo, speakerOn: _speakerOn, localVideo: _localVideo,
      remoteVideo: _remoteVideo, onRemoteVideoChanged: notifyRemoteCamState,
      onTrackReady: () => onRemoteTrackReady?.call(), onParticipantsChanged: () => onLiveKitParticipantsChanged?.call(),
    );
    if (joined) {
      _setP2pPausedForLiveKit(true);
      if (!wantVideo) { _camEnabled = false; _remoteCam = false; attachStreamToElement(_localVideo, null); }
      else if (enableCam) { _camEnabled = true; }
    }
    return joined;
  }

  @override bool isParticipantVideoEnabled(String userId) => _livekit.isConnected ? _livekit.isParticipantVideoEnabled(userId) : _remoteCam;
  @override Widget buildParticipantVideoView(String userId, {Key? key}) => _livekit.isConnected ? _livekit.buildParticipantVideoView(userId, key: key) : buildRemoteVideoView(key: key);
  @override Future<void> showOngoingCallNotification({required String title, required String subtitle, required bool isVideo}) async => _savedPageTitle = updateWebOngoingCallTitle(_savedPageTitle, title);
  @override Future<void> clearOngoingCallNotification() async => _savedPageTitle = updateWebOngoingCallTitle(_savedPageTitle, null);

  @override
  Future<void> leaveLiveKitRoom() async {
    if (!_livekit.isConnected) return;
    await _livekit.leave();
    _setP2pPausedForLiveKit(false);
    _attachRemoteP2pElements();
    onRemoteTrackReady?.call();
  }
  List<web.MediaStreamTrack> _collectLiveVideoTracks() => collectLiveVideoTracks(_localStream);

  @override
  Future<void> setMicMuted(bool muted) async {
    _muted = muted;
    if (_livekit.isConnected) {
      await _livekit.setMicMuted(muted);
      return;
    }
    setMediaStreamTracksEnabled(_localStream, audio: !muted);
    _peer.setAudioSendersMuted(muted);
  }

  @override
  Future<bool> setCamEnabled(bool enabled) async {
    if (_livekit.isConnected) {
      if (enabled) _livekit.setAllowRemoteVideo(true);
      _camEnabled = await _livekit.setCamEnabled(enabled);
      return _camEnabled;
    }
    if (_localStream == null) return false;
    final tracks = enabled ? await _ensureLocalVideoTracks() : _collectLiveVideoTracks();
    if (enabled && tracks.isEmpty) {
      _camEnabled = false;
      _peer.sendCamState(false);
      return false;
    }
    for (final t in tracks) { t.enabled = enabled; }
    _camEnabled = enabled && tracks.isNotEmpty;
    if (_camEnabled) renderLocalVideoPreview(_localVideo, _localStream, facingMode: _facingMode, blurSigma: _localVideoBlurSigma);
    _peer.sendCamState(_camEnabled);
    return _camEnabled;
  }

  @override
  Future<void> flipCamera() async {
    if (!_camEnabled || _localStream == null) return;
    final switched = await switchWebCameraTrack(localStream: _localStream!, currentFacingMode: _facingMode, currentDeviceId: _activeVideoDeviceId);
    _facingMode = switched.facingMode;
    _activeVideoDeviceId = switched.deviceId;
    if (switched.track == null) {
      if (_collectLiveVideoTracks().isEmpty) await setCamEnabled(true);
      applyLocalVideoVisualStyle(_localVideo, mirrored: _facingMode == 'user', blurSigma: _localVideoBlurSigma);
      return;
    }
    renderLocalVideoPreview(_localVideo, _localStream, facingMode: _facingMode, blurSigma: _localVideoBlurSigma);
    _peer.replaceVideoTrack(switched.track!);
  }

  @override
  Future<void> setSpeakerphone(bool enabled) async {
    _speakerOn = enabled;
    _remoteAudio..muted = _livekit.isConnected || !enabled..volume = enabled ? 1.0 : 0.0;
    _livekit.setSpeakerOn(enabled);
  }

  @override
  void setLocalVideoBlur(double sigmaPx) {
    _localVideoBlurSigma = sigmaPx < 0 ? 0.0 : sigmaPx;
    applyLocalVideoVisualStyle(_localVideo, mirrored: _facingMode == 'user', blurSigma: _localVideoBlurSigma);
  }

  @override void notifyRemoteCamState(bool enabled) { _remoteCam = enabled; onRemoteCamChanged?.call(enabled); }
  @override void startOutgoingRingtone() => _audio.startOutgoingTone();
  @override void startIncomingRingtone() => _audio.startIncomingRingtone();
  @override void startCallWaitingTone() => _audio.startCallWaitingTone();
  @override void stopCallWaitingTone() => _audio.stopCallWaitingTone();
  @override void stopTones() => _audio.stopAll();
  @override Future<void> showBackgroundIncomingAlert({required String callerName, required CallMediaMode mediaMode, required String eventTitle, required String payloadJson, VoidCallback? onNotificationClick}) => _audio.showWebNotification(callerName: callerName, mediaMode: mediaMode, eventTitle: eventTitle, onClick: onNotificationClick);
  @override Future<void> clearBackgroundIncomingAlert() async => _audio.stopAll();
  @override void bindIncomingNotificationTap(void Function(String payloadJson) handler) => _audio.primeNotificationPermissionOnGesture();
  @override Future<String?> consumePendingNotificationPayload() async => null;
  void _replayLocal() {
    if (_camEnabled && _localStream != null) attachStreamToElement(_localVideo, _localStream, forceReplay: true);
  }
  void _replayRemote() {
    if (_remoteStream != null) attachStreamToElement(_remoteVideo, _remoteStream, forceReplay: true);
  }
  @override Widget buildLocalVideoView({Key? key}) => buildWebCallVideoSlot(key: key, viewType: _localViewType, ensureRegistered: _ensureInit, onReplay: _replayLocal);
  @override Widget buildRemoteVideoView({Key? key}) => buildWebCallVideoSlot(key: key, viewType: _remoteViewType, ensureRegistered: _ensureInit, onReplay: _replayRemote);
  Future<void> _resetMediaAndPeer({required bool clearPendingIce}) async {
    _audio.stopAll();
    await _livekit.leave();
    _peer.close(clearPendingIce: clearPendingIce);
    clearCallMediaElements(
      localStream: _localStream, remoteStream: _remoteStream,
      localVideo: _localVideo, remoteVideo: _remoteVideo, remoteAudio: _remoteAudio,
    );
    _localStream = _remoteStream = null;
    _muted = _camEnabled = _remoteCam = _previewingLocalVideo = _calleeTracksPending = _hasPublishedVideo = false;
    _localVideoBlurSigma = 0.0;
  }
  @override Future<void> teardownConnection() => _resetMediaAndPeer(clearPendingIce: true);
  @override void dispose() { teardownConnection(); _audio.dispose(); _remoteAudio.remove(); }
}
