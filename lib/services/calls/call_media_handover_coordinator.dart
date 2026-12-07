import 'dart:async';

import 'package:flutter/foundation.dart';

import 'call_group_coordinator.dart';
import 'call_models.dart';
import 'call_rtc_engine.dart';
import 'call_signaling_transport.dart';

/// Handles Voice->Video SDP renegotiation, media_mode toggles, and LiveKit SFU room handovers.
class CallMediaHandoverCoordinator {
  final CallRtcEngine rtc;
  final CallSignalingTransport transport;
  final CallGroupCoordinator group;
  final VoidCallback onChanged;
  final CallSessionInfo? Function() getSession;
  final void Function(CallSessionInfo updated) setSession;
  final CallPhase Function() getPhase;
  final void Function(String signalType, Map<String, dynamic> payload, {CallMediaMode? mode}) postBestEffort;
  final Future<void> Function(bool enabled) notifyCamState;

  String _lastRenegOfferSdp = '';
  String _joinedLiveKitRoom = '';
  Future<void>? _renegInFlight;
  Map<String, dynamic>? _pendingLiveKitJoin;

  CallMediaHandoverCoordinator({
    required this.rtc,
    required this.transport,
    required this.group,
    required this.onChanged,
    required this.getSession,
    required this.setSession,
    required this.getPhase,
    required this.postBestEffort,
    required this.notifyCamState,
  });

  Future<bool> upgradeVoiceToVideo() async {
    if (_renegInFlight != null) await _renegInFlight;
    final s = getSession();
    if (s == null || getPhase() != CallPhase.active) return false;
    setSession(s.copyWith(mediaMode: CallMediaMode.video));
    onChanged();
    final completer = Completer<void>();
    _renegInFlight = completer.future;
    try {
      final offerSdp = await rtc.upgradeToVideo();
      if (offerSdp != null) {
        postBestEffort('renegotiate_offer', {'sdp': offerSdp, 'mediaType': 'video'}, mode: CallMediaMode.video);
      }
      unawaited(notifyCamState(rtc.isCamEnabled));
      unawaited(transport.updateSessionMedia(s.effectiveSessionId, 'video'));
      onChanged();
      return true;
    } finally {
      if (!completer.isCompleted) completer.complete();
      if (identical(_renegInFlight, completer.future)) _renegInFlight = null;
    }
  }

  Future<void> handleRenegotiateOffer(Map<String, dynamic> sdp) async {
    final s = getSession();
    if (s == null || sdp.isEmpty) return;
    final rawSdp = sdp['sdp']?.toString() ?? '';
    if (getPhase() != CallPhase.active) {
      setSession(s.copyWith(mediaMode: CallMediaMode.video, offerSdp: rawSdp.isNotEmpty ? rawSdp : s.offerSdp));
      onChanged();
      return;
    }
    if (rawSdp.isNotEmpty && rawSdp == _lastRenegOfferSdp) return;
    _lastRenegOfferSdp = rawSdp;
    if (_renegInFlight != null) await _renegInFlight;
    final completer = Completer<void>();
    _renegInFlight = completer.future;
    try {
      final ans = await rtc.handleRenegotiateOffer(sdp);
      if ((ans['sdp']?.toString() ?? '').isNotEmpty) {
        postBestEffort('renegotiate_answer', {'sdp': ans, 'mediaType': 'video'}, mode: CallMediaMode.video);
      }
      if (rtc.isCamEnabled) unawaited(notifyCamState(true));
      final cur = getSession();
      if (cur != null && cur.mediaMode != CallMediaMode.video) {
        setSession(cur.copyWith(mediaMode: CallMediaMode.video));
      }
      unawaited(transport.updateSessionMedia(s.effectiveSessionId, 'video'));
      onChanged();
    } finally {
      if (!completer.isCompleted) completer.complete();
      if (identical(_renegInFlight, completer.future)) _renegInFlight = null;
    }
  }

  Future<void> handleMediaMode(Map<String, dynamic> payload) async {
    final s = getSession();
    if (s == null) return;
    final raw = (payload['mediaType'] ?? payload['media_type'] ?? '').toString().trim().toLowerCase();
    if (raw != 'voice' && raw != 'video') return;
    final nextMode = raw == 'video' ? CallMediaMode.video : CallMediaMode.voice;
    final changed = s.mediaMode != nextMode;
    if (changed) {
      final updated = s.copyWith(mediaMode: nextMode);
      setSession(updated);
      unawaited(group.syncBackgroundDaemon(inBackground: getPhase() != CallPhase.idle, session: updated));
    }
    if (nextMode == CallMediaMode.voice) {
      await rtc.downgradeToVoice();
    } else if (payload['autoEnableCamera'] == true || changed) {
      if (rtc.isInLiveKitRoom) {
        await rtc.setCamEnabled(true);
      } else if (getPhase() == CallPhase.active && !rtc.isCamEnabled) {
        await upgradeVoiceToVideo();
      }
    }
    onChanged();
  }

  Future<void> joinEventLiveKit(Map<String, dynamic> lk, {required bool wantVideo}) async {
    final url = (lk['url'] ?? '').toString().trim();
    final token = (lk['token'] ?? '').toString().trim();
    final room = (lk['roomName'] ?? '').toString().trim();
    final key = '$room:${wantVideo ? 'video' : 'voice'}:group';
    if (url.isEmpty || token.isEmpty || room.isEmpty || key == _joinedLiveKitRoom) return;
    _joinedLiveKitRoom = key;
    final ok = await rtc.joinLiveKitRoom(
      url: url,
      token: token,
      roomName: room,
      allowMultiParty: true,
      wantVideo: wantVideo,
      autoEnableCamera: wantVideo,
    );
    if (!ok) _joinedLiveKitRoom = '';
    onChanged();
  }

  bool _resolveWantVideo(CallSessionInfo active, Map<String, dynamic> payload) {
    final rawMode = (payload['mediaType'] ?? payload['media_type'] ?? '').toString().trim().toLowerCase();
    if (rawMode.isNotEmpty) return rawMode == 'video';
    return active.mediaMode == CallMediaMode.video;
  }

  Future<void> handleLiveKitJoin(Map<String, dynamic> payload) async {
    final s = getSession();
    if (s == null) return;
    final isEventGrp = payload['groupMode'] == 'event_group';
    if (isEventGrp) group.applyGroupPayload(s, payload);
    final active = getSession() ?? s;
    final wantVideo = _resolveWantVideo(active, payload);
    final nextMode = wantVideo ? CallMediaMode.video : CallMediaMode.voice;
    if (active.mediaMode != nextMode) setSession(active.copyWith(mediaMode: nextMode));
    if (getPhase() == CallPhase.ringingIn) {
      _pendingLiveKitJoin = Map<String, dynamic>.from(payload);
      onChanged();
      return;
    }
    final url = (payload['url'] ?? '').toString().trim();
    final token = (payload['token'] ?? '').toString().trim();
    final room = (payload['roomName'] ?? '').toString().trim();
    final lkKey = '$room:${wantVideo ? 'video' : 'voice'}:${isEventGrp ? 'group' : 'p2p'}';
    if (room.isNotEmpty && lkKey == _joinedLiveKitRoom) return;
    if (!wantVideo) await rtc.downgradeToVoice();
    if (url.isNotEmpty && token.isNotEmpty && room.isNotEmpty) {
      _joinedLiveKitRoom = lkKey;
      final ok = await rtc.joinLiveKitRoom(
        url: url,
        token: token,
        roomName: room,
        targetPeerUserId: isEventGrp ? null : active.peerUserId,
        allowMultiParty: isEventGrp,
        wantVideo: wantVideo,
        autoEnableCamera: payload['autoEnableCamera'] == true || wantVideo,
      );
      if (!ok) _joinedLiveKitRoom = '';
    }
    onChanged();
  }

  Future<void> flushPendingLiveKitAfterAccept() async {
    final pending = _pendingLiveKitJoin;
    _pendingLiveKitJoin = null;
    if (pending != null) await handleLiveKitJoin(pending);
  }

  Future<void> handleLiveKitLeave(Map<String, dynamic> _) async {
    _joinedLiveKitRoom = '';
    await rtc.leaveLiveKitRoom();
    final s = getSession();
    if (getPhase() == CallPhase.active && s?.mediaMode == CallMediaMode.video && rtc.isCamEnabled && !rtc.hasPublishedVideoTrack) {
      await upgradeVoiceToVideo();
    }
    onChanged();
  }

  void reset() {
    _pendingLiveKitJoin = null;
    _lastRenegOfferSdp = '';
    _joinedLiveKitRoom = '';
    _renegInFlight = null;
  }
}
