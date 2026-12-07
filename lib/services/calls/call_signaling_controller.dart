import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../api_client.dart';
import '../app_error_logger.dart';
import '../auth_session_service.dart';
import '../websocket_service.dart';
import 'call_group_coordinator.dart';
import 'call_media_handover_coordinator.dart';
import 'call_models.dart';
import 'call_rtc_engine.dart';
import 'call_signal_packet_handler.dart';
import 'call_signaling_transport.dart';
import 'call_waiting_coordinator.dart';

class CallSignalingController extends ChangeNotifier {
  final CallRtcEngine rtc;
  late final CallSignalingTransport _transport;
  late final CallWaitingCoordinator _waiting = CallWaitingCoordinator(rtc: rtc, transport: _transport, onChanged: _notifySafe);
  late final CallGroupCoordinator _group = CallGroupCoordinator(
    rtc: rtc, transport: _transport, onChanged: _notifySafe, onSessionUpdated: (u) => _session = u,
    onError: (msg) { _errorMessage = msg; _notifySafe(); },
  );
  late final CallMediaHandoverCoordinator _media = CallMediaHandoverCoordinator(
    rtc: rtc, transport: _transport, group: _group, onChanged: _notifySafe,
    getSession: () => _session, setSession: (u) => _session = u,
    getPhase: () => _phase, postBestEffort: _postBestEffort, notifyCamState: notifyCamState,
  );
  final Set<String> _handledOffers = <String>{};
  final List<Map<String, dynamic>> _pendingLocalIce = <Map<String, dynamic>>[];
  final Duration ringTimeout;
  final Duration notAnsweredDisplayDelay;
  Timer? _ringTimer, _notAnsweredTimer;
  CallPhase _phase = CallPhase.idle;
  CallSessionInfo? _session;
  String? _statusMessage, _errorMessage;
  bool _busyStarting = false, _enablePolling = true, _disposed = false, _offerSent = false, _acceptedFromVideoPreview = false;

  CallSignalingController({
    ApiClient? api, AuthSessionService? authSession, CallRtcEngine? rtc,
    this.ringTimeout = const Duration(seconds: 20), this.notAnsweredDisplayDelay = const Duration(milliseconds: 1200),
  }) : rtc = rtc ?? CallRtcEngine(), _transport = CallSignalingTransport(api: api, authSession: authSession) {
    this.rtc.onLocalIceCandidate = _sendIceCandidate;
    this.rtc.onConnectionStateChanged = _handleRtcState;
    this.rtc.onRemoteCamChanged = (_) => _notifySafe();
    this.rtc.onRemoteHangup = () {
      if (_session?.isEventGroup != true) unawaited(_finishLocally('Panggilan selesai'));
    };
    this.rtc.onRemoteTrackReady = _notifySafe;
    this.rtc.onLiveKitParticipantsChanged = _notifySafe;
    this.rtc.onForegroundWake = handleAppResumed;
    this.rtc.onDcRenegotiateOffer = (sdp) => unawaited(_media.handleRenegotiateOffer(sdp));
    this.rtc.onDcRenegotiateAnswer = (sdp) => unawaited(this.rtc.handleRenegotiateAnswer(sdp));
    this.rtc.onDcMediaMode = (p) => unawaited(_media.handleMediaMode(p));
    this.rtc.bindIncomingNotificationTap(_handleNotificationTap);
  }

  void _notifySafe() {
    if (!_disposed) notifyListeners();
  }

  CallPhase get phase => _phase;
  CallSessionInfo? get activeCall => _session;
  CallSessionInfo? get waitingIncomingCall => _waiting.waitingCall;
  bool get isMinimized => _group.isMinimized;
  bool get isUiVisible => (_phase != CallPhase.idle && _session != null) || _waiting.waitingCall != null;
  bool get isFullScreenOverlayVisible => _phase != CallPhase.idle && _session != null && !_group.isMinimized;
  bool get acceptedFromVideoPreview => _acceptedFromVideoPreview;
  bool get canAddParticipants =>
      (_session?.canAddEventParticipants ?? false) && (_phase == CallPhase.active || _phase == CallPhase.ringingOut);
  List<CallGroupMember> get groupRoster => _group.roster;
  bool get isGroupCallView => _session != null && (_session!.isEventGroup || _group.roster.length >= 3);
  Set<String> get activeCallParticipantIds =>
      _phase == CallPhase.idle ? const <String>{} : _group.activeParticipantIds(_session);
  bool isUserInActiveCall(String userId) => _phase != CallPhase.idle && _group.isUserInCall(_session, userId);
  String? get statusMessage => _statusMessage;
  String? get errorMessage => _errorMessage;
  String get currentUserId => _transport.authSession?.currentSession?.userId ?? '';
  Stream<Map<String, dynamic>> get incidentFrames => _transport.incidentFrames;

  void minimizeCall() {
    if (_phase != CallPhase.idle && _session != null) _group.setMinimized(true);
  }

  void expandCall() => _group.setMinimized(false);
  void handleAppBackgrounded() {
    if (_phase != CallPhase.idle && _session != null) {
      _group.setMinimized(true);
      unawaited(_group.syncBackgroundDaemon(inBackground: true, session: _session));
    }
  }

  void handleAppForegrounded() {
    if (_phase == CallPhase.idle || _session == null) {
      unawaited(_group.syncBackgroundDaemon(inBackground: false, session: null));
    } else {
      unawaited(_group.syncBackgroundDaemon(inBackground: true, session: _session));
    }
    handleAppResumed();
  }

  void attachRealtime({CoordinationSocket? socket, bool enablePolling = true}) {
    _enablePolling = enablePolling;
    _transport.attach(
      socket: socket,
      enablePolling: enablePolling,
      isFast: _isFastPoll,
      onPacket: _handleSignalPacket,
      onSignedOut: () => unawaited(_finishLocally(null)),
    );
    unawaited(rtc.consumePendingNotificationPayload().then((raw) {
      if (raw != null && raw.isNotEmpty) _handleNotificationTap(raw);
    }));
  }

  bool get _isFastPoll => _phase != CallPhase.idle;
  void _syncPoll() {
    _transport.reschedulePoll(enablePolling: _enablePolling, isFast: _isFastPoll, onPacket: _handleSignalPacket);
    final armDaemon = (_phase == CallPhase.active || _phase == CallPhase.ringingOut || _phase == CallPhase.connecting) && _session != null;
    unawaited(_group.syncBackgroundDaemon(inBackground: armDaemon, session: armDaemon ? _session : null));
  }
  void handleAppResumed() => unawaited(_transport.pollNow(_handleSignalPacket));

  void _handleNotificationTap(String payloadJson) {
    final parsed = decodeCallNotificationPayload(payloadJson);
    if (parsed == null) return;
    final action = parsed['_notif_action']?.toString() ?? '';
    final inner = parsed['raw'] is Map ? Map<String, dynamic>.from(parsed['raw'] as Map) : parsed;
    unawaited(() async {
      await _handleSignalPacket(inner);
      if (action == 'accept' && _phase == CallPhase.ringingIn) {
        await acceptIncomingCall();
      } else if (action == 'decline' && _phase == CallPhase.ringingIn) {
        await endOrRejectCall();
      }
    }());
  }

  String? _validateOutgoingTarget(String targetUserId) {
    final target = targetUserId.trim(), me = currentUserId.trim();
    if (_busyStarting || _phase != CallPhase.idle) return 'Anda sedang berada dalam panggilan lain.';
    if (target.isEmpty || (me.isNotEmpty && target == me)) return 'Tidak dapat menelepon akun Anda sendiri.';
    if (target.startsWith('usr_adm')) return 'Admin tidak dapat dipanggil dari aplikasi utama.';
    if (isUserInActiveCall(target)) return 'Pengguna ini sudah berada dalam panggilan aktif.';
    if (_transport.api == null || _transport.authHeader.isEmpty) return 'Sesi login diperlukan untuk melakukan panggilan.';
    return null;
  }

  Future<bool> startOutgoingCall({
    required String eventId, required String targetUserId, required String targetName,
    String? targetAvatarData, String? targetAvatarColor, required String eventTitle, required CallMediaMode mediaMode,
  }) async {
    final err = _validateOutgoingTarget(targetUserId);
    if (err != null) { _errorMessage = err; _notifySafe(); return false; }
    _busyStarting = true; _offerSent = false; _pendingLocalIce.clear(); _errorMessage = null; _statusMessage = 'Menyiapkan media & koneksi...';
    final callId = generateCallToken('call');
    _session = CallSessionInfo(callId: callId, eventId: eventId, peerUserId: targetUserId, peerName: targetName, peerAvatarData: targetAvatarData, peerAvatarColor: targetAvatarColor, eventTitle: eventTitle, mediaMode: mediaMode, initiatorId: currentUserId);
    _group.seedRosterFromSession(_session!);
    _phase = CallPhase.ringingOut; _syncPoll(); _notifySafe();
    try {
      return await runGuardedCallAction(
        area: 'calls.start_outgoing', onError: (msg) => _errorMessage = msg, onCleanup: () => _finishLocally(null),
        action: () async {
          await rtc.initialize(iceServers: await _transport.fetchIceServers());
          if (!await rtc.acquireMedia(wantVideo: mediaMode == CallMediaMode.video)) throw StateError('Izin mikrofon/kamera ditolak.');
          final offerRes = await _transport.sendSignal(eventId: eventId, targetUserId: targetUserId, signalType: 'offer', callId: callId, mediaMode: mediaMode, payload: {'sdp': await rtc.createOffer()});
          _offerSent = true;
          for (final c in _pendingLocalIce.toList()) { _postBestEffort('candidate', {'candidate': c}); }
          _pendingLocalIce.clear();
          final isBusy = offerRes['inAnotherCall'] == true || offerRes['callWaiting'] == true;
          _statusMessage = isBusy ? 'Dalam panggilan lain...' : 'Memanggil...';
          rtc.startOutgoingRingtone(); _armRingTimeout(); _notifySafe(); return true;
        },
      );
    } finally { _busyStarting = false; }
  }

  Future<List<EventVolunteerParticipant>> fetchEventInvitees() => _group.fetchEligibleInvitees(_session);

  Future<bool> addParticipantToCall(EventVolunteerParticipant target) async {
    final s = _session;
    if (s == null || (_phase != CallPhase.active && _phase != CallPhase.ringingOut)) return false;
    final res = await _group.addParticipant(session: s, target: target);
    if (res == null) return false;
    final lk = res['livekit'] is Map ? Map<String, dynamic>.from(res['livekit'] as Map) : null;
    if (lk != null && lk['configured'] == true) {
      await _media.joinEventLiveKit(lk, wantVideo: (_session?.mediaMode ?? s.mediaMode) == CallMediaMode.video);
    }
    return true;
  }

  Future<bool> startIncomingVideoPreview() async {
    final s = _session;
    if (_disposed || s == null || _phase != CallPhase.ringingIn || s.mediaMode != CallMediaMode.video) return false;
    final ok = await rtc.startLocalVideoPreview();
    if (!_disposed && ok) _notifySafe();
    return ok;
  }

  Future<void> acceptIncomingCall() async {
    final s = _session;
    if (s == null || _phase != CallPhase.ringingIn) return;
    _acceptedFromVideoPreview = s.mediaMode == CallMediaMode.video && rtc.isPreviewingLocalVideo;
    _ringTimer?.cancel(); rtc.stopTones(); await rtc.clearBackgroundIncomingAlert();
    _offerSent = true; _pendingLocalIce.clear();
    _phase = CallPhase.connecting; _statusMessage = 'Menghubungkan...'; _notifySafe();
    await runGuardedCallAction(
      area: 'calls.accept_incoming', onError: (msg) => _errorMessage = msg, onCleanup: endOrRejectCall,
      action: () async {
        await rtc.initialize(iceServers: await _transport.fetchIceServers());
        if (!await rtc.acquireMedia(wantVideo: s.mediaMode == CallMediaMode.video, isCallee: true)) throw StateError('Izin mikrofon ditolak.');
        if (s.isEventGroup) {
          final res = await _group.joinGroup(s);
          if (res == null) throw StateError('Panggilan grup sudah tidak tersedia.');
          final lk = res['livekit'] is Map ? Map<String, dynamic>.from(res['livekit'] as Map) : s.pendingInviteLiveKit;
          if (lk != null && lk['configured'] == true) {
            await _media.joinEventLiveKit(lk, wantVideo: s.mediaMode == CallMediaMode.video);
          }
          _phase = CallPhase.active; _statusMessage = null; _syncPoll(); _notifySafe();
          return true;
        }
        final ans = await rtc.handleOfferAndCreateAnswer({'type': 'offer', 'sdp': s.offerSdp ?? ''});
        await _transport.sendSignal(eventId: s.eventId, targetUserId: s.peerUserId, signalType: 'answer', callId: s.callId, mediaMode: s.mediaMode, payload: {'sdp': ans});
        _phase = CallPhase.active;
        if (s.mediaMode == CallMediaMode.video) unawaited(notifyCamState(rtc.isCamEnabled));
        _statusMessage = null; _syncPoll(); _notifySafe();
        unawaited(_media.flushPendingLiveKitAfterAccept());
        return true;
      },
    );
  }

  Future<void> endOrRejectCall() async {
    final s = _session, sigType = _phase == CallPhase.ringingIn ? 'reject' : 'hangup';
    if (s != null) {
      if (s.isEventGroup) {
        await _group.leaveGroup(s, reason: sigType);
      } else {
        try { await _transport.sendSignal(eventId: s.eventId, targetUserId: s.peerUserId, signalType: sigType, callId: s.callId, mediaMode: s.mediaMode); }
        on StateError catch (err) { ignoreExpectedCleanup('calls.end_signal', err); } on Exception catch (err) { ignoreExpectedCleanup('calls.end_signal', err); }
      }
      unawaited(_transport.clearSignals(s.effectiveSessionId));
    }
    await _finishLocally(null);
  }

  void _postBestEffort(String signalType, Map<String, dynamic> payload, {CallMediaMode? mode}) {
    final s = _session;
    if (s == null) return;
    unawaited(
      _transport.sendSignal(eventId: s.eventId, targetUserId: s.peerUserId, signalType: signalType, callId: s.callId, mediaMode: mode ?? s.mediaMode, payload: payload).catchError((Object err) {
        ignoreExpectedCleanup('calls.$signalType', err);
        return const <String, dynamic>{};
      }),
    );
  }

  void _sendIceCandidate(Map<String, dynamic> c) {
    if (_phase == CallPhase.idle || _session?.isEventGroup == true) return;
    if (!_offerSent) { _pendingLocalIce.add(c); return; }
    _postBestEffort('candidate', {'candidate': c});
  }

  Future<void> notifyCamState(bool enabled) async => _postBestEffort('cam_state', {'enabled': enabled, 'seq': DateTime.now().millisecondsSinceEpoch}, mode: _session?.mediaMode ?? CallMediaMode.video);
  Future<bool> upgradeVoiceToVideo() => _media.upgradeVoiceToVideo();
  Future<void> declineWaitingCall() async => _waiting.decline();

  Future<void> acceptWaitingCall() async {
    final w = _waiting.takeForAccept();
    if (w == null) return;
    await endOrRejectCall();
    if (_disposed) return;
    _session = w; _group.seedRosterFromSession(w); _phase = CallPhase.ringingIn; _statusMessage = 'Menghubungkan...'; _notifySafe();
    await acceptIncomingCall();
  }

  Future<void> _handleSignalPacket(Map<String, dynamic> pkt) async {
    if (_disposed) return;
    await applyIncomingCallSignal(
      pkt: pkt, currentPhase: _phase, currentSession: _session, handledOffers: _handledOffers,
      onUpdateLastMs: (ts) { if (ts > _transport.lastSignalMs) _transport.lastSignalMs = ts; },
      onIncomingOffer: (incoming, raw) async {
        _session = incoming; _group.seedRosterFromSession(incoming); _phase = CallPhase.ringingIn; _statusMessage = 'Panggilan masuk...'; _syncPoll(); rtc.startIncomingRingtone();
        unawaited(rtc.showBackgroundIncomingAlert(callerName: incoming.peerName, mediaMode: incoming.mediaMode, eventTitle: incoming.eventTitle, payloadJson: jsonEncode(raw)));
        _armRingTimeout(); _notifySafe();
      },
      onAnswer: (sdp) async {
        _ringTimer?.cancel(); rtc.stopTones(); await rtc.handleAnswer(sdp);
        _phase = CallPhase.active; _statusMessage = null; _syncPoll();
        if (_session?.mediaMode == CallMediaMode.video) unawaited(notifyCamState(rtc.isCamEnabled));
        _notifySafe();
      },
      onCandidate: rtc.addIceCandidate,
      onRemoteCamState: (enabled) {
        if (enabled && _session != null && _session!.mediaMode != CallMediaMode.video) _session = _session!.copyWith(mediaMode: CallMediaMode.video);
        rtc.notifyRemoteCamState(enabled);
      },
      onRemoteEnd: _finishLocally,
      onRenegotiateOffer: _media.handleRenegotiateOffer,
      onRenegotiateAnswer: rtc.handleRenegotiateAnswer,
      onLiveKitJoin: _media.handleLiveKitJoin,
      onLiveKitLeave: _media.handleLiveKitLeave,
      onMediaMode: _media.handleMediaMode,
      onGroupRoster: (p) async { if (_session != null) _group.applyGroupPayload(_session!, p); },
      onCallWaitingOffer: (w, _) async => _waiting.onIncomingWaitingOffer(w),
      onPeerBusy: (_) async { _statusMessage = 'Dalam panggilan lain...'; _notifySafe(); },
      onWaitingCallEnded: (cid) async => _waiting.clearIfMatches(cid),
    );
  }

  void _handleRtcState(String st) {
    if (st == 'connected' && _phase != CallPhase.active) { _ringTimer?.cancel(); rtc.stopTones(); _phase = CallPhase.active; _statusMessage = null; _syncPoll(); _notifySafe(); }
    else if ((st == 'failed' || st == 'closed') && _session?.isEventGroup != true) { unawaited(_finishLocally('Koneksi panggilan terputus')); }
  }

  void _armRingTimeout() {
    _ringTimer?.cancel(); _notAnsweredTimer?.cancel();
    _ringTimer = Timer(ringTimeout, () {
      if (_disposed) return;
      if (_phase == CallPhase.ringingOut) { unawaited(_handleOutgoingNotAnswered()); }
      else if (_phase == CallPhase.ringingIn) { unawaited(_finishLocally('Not answered')); }
    });
  }

  Future<void> _handleOutgoingNotAnswered() async {
    final s = _session;
    if (s == null || _phase != CallPhase.ringingOut) return;
    rtc.stopTones(); _statusMessage = 'Not answered'; _notifySafe();
    if (s.isEventGroup) { await _group.leaveGroup(s, reason: 'timeout'); }
    else {
      try { await _transport.sendSignal(eventId: s.eventId, targetUserId: s.peerUserId, signalType: 'hangup', callId: s.callId, mediaMode: s.mediaMode, payload: const {'reason': 'not_answered'}); }
      on StateError catch (err) { ignoreExpectedCleanup('calls.timeout_hangup', err); } on Exception catch (err) { ignoreExpectedCleanup('calls.timeout_hangup', err); }
    }
    unawaited(_transport.clearSignals(s.effectiveSessionId));
    if (notAnsweredDisplayDelay <= Duration.zero) { await _finishLocally('Not answered'); return; }
    _notAnsweredTimer?.cancel();
    _notAnsweredTimer = Timer(notAnsweredDisplayDelay, () { if (!_disposed && _phase == CallPhase.ringingOut) unawaited(_finishLocally('Not answered')); });
  }

  Future<void> _finishLocally(String? msg) async { _ringTimer?.cancel(); _notAnsweredTimer?.cancel(); _offerSent = false; _acceptedFromVideoPreview = false; _pendingLocalIce.clear(); _media.reset(); _group.reset(); await rtc.teardownConnection(); _phase = CallPhase.idle; _session = null; _statusMessage = msg; _syncPoll(); _notifySafe(); }
  void clearError() { if (_errorMessage != null) { _errorMessage = null; _notifySafe(); } }
  @override
  void dispose() { _disposed = true; _transport.dispose(); _ringTimer?.cancel(); _notAnsweredTimer?.cancel(); _waiting.dispose(); _group.reset(); rtc.dispose(); super.dispose(); }
}
