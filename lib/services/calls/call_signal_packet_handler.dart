import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../app_error_logger.dart';
import 'call_models.dart';

Map<String, dynamic> _asSignalMap(dynamic raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};

CallSessionInfo _buildIncomingOfferSession(
  String callId,
  Map<String, dynamic> pkt,
  Map<String, dynamic> payload,
) {
  final sdp = _asSignalMap(payload['sdp']);
  final mode = pkt['media_type'] == 'video' ? CallMediaMode.video : CallMediaMode.voice;
  final isGroup = payload['isEventGroup'] == true || payload['groupMode'] == 'event_group';
  final gid = (payload['groupSessionId'] ?? '').toString().trim();
  final lkMap = payload['livekit'] is Map ? Map<String, dynamic>.from(payload['livekit'] as Map) : null;
  final rawRoster = payload['roster'] is List ? payload['roster'] as List : const [];
  final members = [
    for (final item in rawRoster)
      if (item is Map) CallGroupMember.fromJson(Map<String, dynamic>.from(item)),
  ];
  return CallSessionInfo(
    callId: callId,
    eventId: (pkt['event_id'] ?? '').toString(),
    peerUserId: (pkt['from_user_id'] ?? '').toString(),
    peerName: (pkt['caller_name'] ?? 'Peserta Event').toString(),
    peerAvatarData: pkt['caller_avatar_data']?.toString(),
    peerAvatarColor: pkt['caller_avatar_color']?.toString(),
    eventTitle: (pkt['event_title'] ?? 'Event Commensys').toString(),
    mediaMode: mode,
    isIncoming: true,
    offerSdp: sdp['sdp']?.toString(),
    isEventGroup: isGroup,
    groupSessionId: gid.isNotEmpty ? gid : null,
    roomName: payload['roomName']?.toString(),
    initiatorId: payload['initiatorId']?.toString(),
    groupMembers: members,
    pendingInviteLiveKit: lkMap,
  );
}

Future<void> _dispatchActiveSessionSignal({
  required String type,
  required Map<String, dynamic> payload,
  required Future<void> Function(Map<String, dynamic> sdp) onAnswer,
  required Future<void> Function(Map<String, dynamic> candidate) onCandidate,
  required ValueChanged<bool> onRemoteCamState,
  required Future<void> Function(String reason) onRemoteEnd,
  Future<void> Function(Map<String, dynamic> sdp)? onRenegotiateOffer,
  Future<void> Function(Map<String, dynamic> sdp)? onRenegotiateAnswer,
  Future<void> Function(Map<String, dynamic> payload)? onLiveKitJoin,
  Future<void> Function(Map<String, dynamic> payload)? onLiveKitLeave,
  Future<void> Function(Map<String, dynamic> payload)? onMediaMode,
  Future<void> Function(Map<String, dynamic> payload)? onGroupRoster,
  Future<void> Function(Map<String, dynamic> payload)? onPeerBusy,
}) async {
  switch (type) {
    case 'answer':
      await onAnswer(_asSignalMap(payload['sdp']));
    case 'renegotiate_offer':
      await onRenegotiateOffer?.call(_asSignalMap(payload['sdp']));
    case 'renegotiate_answer':
      await onRenegotiateAnswer?.call(_asSignalMap(payload['sdp']));
    case 'livekit_join':
      await onLiveKitJoin?.call(payload);
    case 'livekit_leave':
      await onLiveKitLeave?.call(payload);
    case 'media_mode':
      await onMediaMode?.call(payload);
    case 'group_roster':
      await onGroupRoster?.call(payload);
    case 'busy':
      await onPeerBusy?.call(payload);
    case 'candidate':
      final cand = payload['candidate'] is Map ? _asSignalMap(payload['candidate']) : payload;
      await onCandidate(cand);
    case 'cam_state':
      onRemoteCamState(payload['enabled'] == true);
    case 'hangup':
      await onRemoteEnd('Panggilan selesai');
    case 'reject':
      final isBusy = payload['reason']?.toString() == 'in_another_call';
      await onRemoteEnd(isBusy ? 'Pengguna sedang dalam panggilan lain' : 'Panggilan ditolak');
  }
}

void _rememberOffer(Set<String> handledOffers, String callId) {
  handledOffers.add(callId);
  if (handledOffers.length > 60) handledOffers.remove(handledOffers.first);
}

bool _matchesActiveSession(CallSessionInfo? session, String callId, Map<String, dynamic> payload) {
  if (session == null) return false;
  if (session.callId == callId) return true;
  final activeGid = session.groupSessionId;
  if (activeGid == null) return false;
  return activeGid == callId || payload['groupSessionId']?.toString() == activeGid;
}

Future<void> _handleOfferPacket({
  required String callId,
  required Map<String, dynamic> pkt,
  required Map<String, dynamic> payload,
  required CallPhase currentPhase,
  required CallSessionInfo? currentSession,
  required Set<String> handledOffers,
  required Future<void> Function(CallSessionInfo incomingSession, Map<String, dynamic> rawPkt) onIncomingOffer,
  Future<void> Function(CallSessionInfo waitingSession, Map<String, dynamic> rawPkt)? onCallWaitingOffer,
}) async {
  if (handledOffers.contains(callId)) return;
  if (currentPhase != CallPhase.idle) {
    if (currentSession?.callId == callId || currentSession?.groupSessionId == callId) return;
    _rememberOffer(handledOffers, callId);
    await onCallWaitingOffer?.call(_buildIncomingOfferSession(callId, pkt, payload), pkt);
    return;
  }
  _rememberOffer(handledOffers, callId);
  await onIncomingOffer(_buildIncomingOfferSession(callId, pkt, payload), pkt);
}

/// Pure signal packet reducer extracted from CallSignalingController to stay compact & testable.
Future<void> applyIncomingCallSignal({
  required Map<String, dynamic> pkt,
  required CallPhase currentPhase,
  required CallSessionInfo? currentSession,
  required Set<String> handledOffers,
  required ValueSetter<int> onUpdateLastMs,
  required Future<void> Function(CallSessionInfo incomingSession, Map<String, dynamic> rawPkt) onIncomingOffer,
  required Future<void> Function(Map<String, dynamic> sdp) onAnswer,
  required Future<void> Function(Map<String, dynamic> candidate) onCandidate,
  required ValueChanged<bool> onRemoteCamState,
  required Future<void> Function(String reason) onRemoteEnd,
  Future<void> Function(Map<String, dynamic> sdp)? onRenegotiateOffer,
  Future<void> Function(Map<String, dynamic> sdp)? onRenegotiateAnswer,
  Future<void> Function(Map<String, dynamic> payload)? onLiveKitJoin,
  Future<void> Function(Map<String, dynamic> payload)? onLiveKitLeave,
  Future<void> Function(Map<String, dynamic> payload)? onMediaMode,
  Future<void> Function(Map<String, dynamic> payload)? onGroupRoster,
  Future<void> Function(CallSessionInfo waitingSession, Map<String, dynamic> rawPkt)? onCallWaitingOffer,
  Future<void> Function(Map<String, dynamic> payload)? onPeerBusy,
  Future<void> Function(String callId)? onWaitingCallEnded,
}) async {
  onUpdateLastMs((pkt['created_at_ms'] as num?)?.toInt() ?? 0);
  final callId = (pkt['call_id'] ?? '').toString().trim();
  final type = (pkt['signal_type'] ?? '').toString().trim();
  if (callId.isEmpty || type.isEmpty) return;
  final payload = _asSignalMap(pkt['payload']);

  if (type == 'offer') {
    await _handleOfferPacket(
      callId: callId,
      pkt: pkt,
      payload: payload,
      currentPhase: currentPhase,
      currentSession: currentSession,
      handledOffers: handledOffers,
      onIncomingOffer: onIncomingOffer,
      onCallWaitingOffer: onCallWaitingOffer,
    );
    return;
  }
  if (!_matchesActiveSession(currentSession, callId, payload)) {
    if (type == 'hangup' || type == 'reject') await onWaitingCallEnded?.call(callId);
    return;
  }
  await _dispatchActiveSessionSignal(
    type: type,
    payload: payload,
    onAnswer: onAnswer,
    onCandidate: onCandidate,
    onRemoteCamState: onRemoteCamState,
    onRemoteEnd: onRemoteEnd,
    onRenegotiateOffer: onRenegotiateOffer,
    onRenegotiateAnswer: onRenegotiateAnswer,
    onLiveKitJoin: onLiveKitJoin,
    onLiveKitLeave: onLiveKitLeave,
    onMediaMode: onMediaMode,
    onGroupRoster: onGroupRoster,
    onPeerBusy: onPeerBusy,
  );
}

Map<String, dynamic>? decodeCallNotificationPayload(String raw) {
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  } on FormatException catch (err) {
    ignoreExpectedCleanup('calls.notification_payload', err);
    return null;
  }
}

/// Runs a call setup/accept transition with typed error logging and readable UI formatting.
Future<bool> runGuardedCallAction({
  required String area,
  required Future<bool> Function() action,
  required void Function(String message) onError,
  required Future<void> Function() onCleanup,
}) async {
  try {
    return await action();
  } on StateError catch (err, st) {
    recordHandledError(area, err, st);
    onError(extractReadableApiError(err, fallback: '$err'.replaceFirst(RegExp(r'^Bad state:\s*'), '')));
  } on Exception catch (err, st) {
    recordHandledError(area, err, st);
    onError(extractReadableApiError(err, fallback: '$err'.replaceFirst('Exception: ', '')));
  }
  await onCleanup();
  return false;
}
