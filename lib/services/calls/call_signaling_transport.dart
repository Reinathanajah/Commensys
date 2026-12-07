import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/api_http_exception.dart';
import '../api_client.dart';
import '../app_error_logger.dart';
import '../auth_session_service.dart';
import '../websocket_service.dart';
import 'call_models.dart';

/// Handles WS `call.signal` push, adaptive HTTP fallback polling, ICE lookup, & signal REST posts.
class CallSignalingTransport {
  final ApiClient? api;
  final AuthSessionService? authSession;
  final StreamController<Map<String, dynamic>> _incidentCtrl = StreamController<Map<String, dynamic>>.broadcast();
  StreamSubscription<Map<String, dynamic>>? _wsSub;
  void Function()? _sessionListener, _socketConnListener;
  CoordinationSocket? _socket;
  Timer? _pollTimer;
  int lastSignalMs = 0;
  String _boundUid = '';

  CallSignalingTransport({this.api, this.authSession});

  Stream<Map<String, dynamic>> get incidentFrames => _incidentCtrl.stream;
  String get authHeader => authSession?.currentSession?.authorizationHeader ?? '';

  void _detachListeners() {
    if (_sessionListener != null) authSession?.sessionListenable.removeListener(_sessionListener!);
    if (_socketConnListener != null) _socket?.connectionState.removeListener(_socketConnListener!);
    _sessionListener = null;
    _socketConnListener = null;
  }

  void _routeWsFrame(
    Map<String, dynamic> frame,
    Future<void> Function(Map<String, dynamic> pkt) onPacket,
    VoidCallback? onSignedOut,
  ) {
    final type = frame['type']?.toString() ?? '';
    if (type == 'call.signal' && frame['packet'] is Map) {
      unawaited(onPacket(Map<String, dynamic>.from(frame['packet'] as Map)));
    } else if (type == 'account.deleted') {
      final activeUid = authSession?.currentSession?.userId ?? '';
      final targetUid = (frame['user_id'] ?? frame['target_user_id'] ?? '').toString().trim();
      if (activeUid.isNotEmpty && targetUid == activeUid) onSignedOut?.call();
    } else if (type.startsWith('incident.')) {
      _incidentCtrl.add(frame);
    }
  }

  void _attachListeners({
    required CoordinationSocket? socket,
    required bool enablePolling,
    required bool isFast,
    required Future<void> Function(Map<String, dynamic> pkt) onPacket,
    VoidCallback? onSignedOut,
  }) {
    if (authSession != null) {
      _sessionListener = () {
        final nextUid = authSession?.currentSession?.userId ?? '';
        if (nextUid != _boundUid) {
          _boundUid = nextUid;
          lastSignalMs = 0;
        }
        final authed = authSession?.isAuthenticated ?? false;
        if (!authed) onSignedOut?.call();
        reschedulePoll(enablePolling: enablePolling && authed, isFast: isFast, onPacket: onPacket);
        if (enablePolling && authed) unawaited(pollNow(onPacket));
      };
      authSession!.sessionListenable.addListener(_sessionListener!);
    }
    if (enablePolling && socket != null) {
      _socketConnListener = () {
        if (socket.isConnected && (authSession?.isAuthenticated ?? false)) unawaited(pollNow(onPacket));
      };
      socket.connectionState.addListener(_socketConnListener!);
    }
  }

  void attach({
    CoordinationSocket? socket,
    required bool enablePolling,
    required bool isFast,
    required Future<void> Function(Map<String, dynamic> pkt) onPacket,
    VoidCallback? onSignedOut,
  }) {
    _detachListeners();
    _wsSub?.cancel();
    _socket = socket;
    _boundUid = authSession?.currentSession?.userId ?? '';
    _wsSub = socket?.messages.listen((frame) => _routeWsFrame(frame, onPacket, onSignedOut));
    _attachListeners(socket: socket, enablePolling: enablePolling, isFast: isFast, onPacket: onPacket, onSignedOut: onSignedOut);
    final isAuthed = authSession?.isAuthenticated ?? true;
    reschedulePoll(enablePolling: enablePolling && isAuthed, isFast: isFast, onPacket: onPacket);
    if (enablePolling && isAuthed) unawaited(pollNow(onPacket));
  }

  void reschedulePoll({required bool enablePolling, required bool isFast, required Future<void> Function(Map<String, dynamic> pkt) onPacket}) {
    _pollTimer?.cancel();
    if (!enablePolling || api == null) return;
    _pollTimer = Timer.periodic(Duration(seconds: isFast ? 2 : 7), (_) => unawaited(pollNow(onPacket)));
  }

  Future<void> pollNow(Future<void> Function(Map<String, dynamic> pkt) onPacket) async {
    final client = api;
    final auth = authHeader;
    if (client == null || auth.isEmpty) return;
    try {
      final res = await client.pollCallSignals(afterMs: 0, authorizationHeader: auth);
      for (final raw in (res['signals'] as List?) ?? const []) {
        if (raw is Map) await onPacket(Map<String, dynamic>.from(raw));
      }
    } on ApiHttpException catch (err, st) {
      recordHandledError('calls.poll_signals', err, st);
    } on Exception catch (err, st) {
      recordHandledError('calls.poll_signals', err, st);
    }
  }

  Future<List<Map<String, dynamic>>> fetchIceServers() async {
    final client = api;
    final auth = authHeader;
    if (client == null || auth.isEmpty) return const [{'urls': 'stun:stun.l.google.com:19302'}];
    try {
      final res = await client.fetchWebRtcIceConfig(authorizationHeader: auth);
      return [for (final item in (res['iceServers'] as List?) ?? const []) if (item is Map) Map<String, dynamic>.from(item)];
    } on ApiHttpException catch (err, st) {
      recordHandledError('calls.ice_config', err, st);
    } on Exception catch (err) {
      ignoreExpectedCleanup('calls.ice_config', err);
    }
    return const [{'urls': 'stun:stun.l.google.com:19302'}];
  }

  Future<Map<String, dynamic>> sendSignal({
    required String eventId, required String targetUserId,
    required String signalType, required String callId,
    required CallMediaMode mediaMode, Map<String, dynamic> payload = const <String, dynamic>{},
  }) async {
    final client = api;
    final auth = authHeader;
    if (client == null || auth.isEmpty) return const <String, dynamic>{};
    return client.sendCallSignal(
      eventId: eventId, targetUserId: targetUserId, signalType: signalType,
      callId: callId, nonce: generateCallToken('n'),
      mediaType: mediaMode == CallMediaMode.video ? 'video' : 'voice',
      payload: payload, authorizationHeader: auth,
    );
  }

  Future<void> clearSignals(String callId) async {
    final client = api;
    final auth = authHeader;
    if (client == null || auth.isEmpty) return;
    await client.clearCallSignals(callId: callId, authorizationHeader: auth).catchError(
      (Object err) { ignoreExpectedCleanup('calls.clear_signals', err); return <String, dynamic>{}; },
    );
  }

  Future<void> updateSessionMedia(String sessionId, String mediaType) async {
    final client = api;
    final auth = authHeader;
    if (client == null || auth.isEmpty || sessionId.isEmpty) return;
    await client.updateCallSessionMedia(sessionId: sessionId, mediaType: mediaType, authorizationHeader: auth).catchError(
      (Object err) { ignoreExpectedCleanup('calls.update_media', err); return <String, dynamic>{}; },
    );
  }

  Future<List<EventVolunteerParticipant>> fetchEventParticipants(String eventId) async {
    final client = api;
    final auth = authHeader;
    if (client == null || auth.isEmpty || eventId.trim().isEmpty) return const <EventVolunteerParticipant>[];
    final res = await client.fetchEventParticipants(eventId: eventId.trim(), authorizationHeader: auth);
    final out = <EventVolunteerParticipant>[];
    final seen = <String>{};
    void addRaw(dynamic raw, {required String roleOverride}) {
      if (raw is! Map) return;
      final map = Map<String, dynamic>.from(raw);
      final rawRole = (map['role'] ?? '').toString().trim().toLowerCase();
      final uid = (map['user_id'] ?? map['userId'] ?? '').toString().trim();
      final isAdmin = uid.startsWith('usr_adm') || rawRole == 'admin';
      if (uid.isEmpty || isAdmin || seen.contains(uid)) return;
      map['role'] = roleOverride;
      final p = EventVolunteerParticipant.fromJson(map);
      seen.add(p.userId);
      out.add(p);
    }
    addRaw(res['reporter'], roleOverride: 'reporter');
    for (final item in (res['volunteers'] as List?) ?? const []) {
      addRaw(item, roleOverride: 'volunteer');
    }
    return out;
  }

  Future<Map<String, dynamic>> addEventGroupParticipant({
    required String eventId,
    required String callId,
    required String targetUserId,
    required CallMediaMode mediaMode,
  }) async {
    final client = api;
    final auth = authHeader;
    if (client == null || auth.isEmpty) return const <String, dynamic>{};
    return client.addEventGroupCallParticipant(
      eventId: eventId,
      callId: callId,
      targetUserId: targetUserId,
      mediaType: mediaMode == CallMediaMode.video ? 'video' : 'voice',
      authorizationHeader: auth,
    );
  }

  Future<Map<String, dynamic>> joinEventGroupCall({
    required String eventId,
    required String groupSessionId,
  }) async {
    final client = api;
    final auth = authHeader;
    if (client == null || auth.isEmpty) return const <String, dynamic>{};
    return client.joinEventGroupCall(
      eventId: eventId,
      groupSessionId: groupSessionId,
      authorizationHeader: auth,
    );
  }

  Future<Map<String, dynamic>> leaveEventGroupCall({
    required String eventId,
    required String groupSessionId,
    String reason = 'left',
  }) async {
    final client = api;
    final auth = authHeader;
    if (client == null || auth.isEmpty) return const <String, dynamic>{};
    return client.leaveEventGroupCall(
      eventId: eventId,
      groupSessionId: groupSessionId,
      reason: reason,
      authorizationHeader: auth,
    );
  }

  void dispose() {
    _detachListeners();
    _wsSub?.cancel();
    _pollTimer?.cancel();
    unawaited(_incidentCtrl.close());
  }
}
