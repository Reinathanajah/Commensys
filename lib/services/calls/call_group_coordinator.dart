import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app_error_logger.dart';
import 'call_models.dart';
import 'call_rtc_engine.dart';
import 'call_signaling_transport.dart';

/// Coordinates Main App Event Group Calls (free-for-all registered participants,
/// zero-admin guard, >=2 leave persistence, minimize state, & background daemon banner).
class CallGroupCoordinator {
  final CallRtcEngine rtc;
  final CallSignalingTransport transport;
  final VoidCallback onChanged;
  final void Function(CallSessionInfo updated) onSessionUpdated;
  final void Function(String message) onError;

  bool _minimized = false;
  List<CallGroupMember> _roster = const <CallGroupMember>[];

  CallGroupCoordinator({
    required this.rtc,
    required this.transport,
    required this.onChanged,
    required this.onSessionUpdated,
    required this.onError,
  });

  bool get isMinimized => _minimized;
  List<CallGroupMember> get roster => _roster;
  String get currentUserId => transport.authSession?.currentSession?.userId ?? '';

  Set<String> activeParticipantIds(CallSessionInfo? activeSession) {
    final ids = <String>{};
    if (activeSession != null && activeSession.peerUserId.isNotEmpty) {
      ids.add(activeSession.peerUserId);
    }
    for (final m in _roster) {
      if (m.userId.isNotEmpty && !m.isSelf) ids.add(m.userId);
    }
    return ids;
  }

  bool isUserInCall(CallSessionInfo? activeSession, String userId) {
    final clean = userId.trim();
    if (clean.isEmpty) return false;
    return activeParticipantIds(activeSession).contains(clean);
  }

  void setMinimized(bool minimized) {
    if (_minimized == minimized) return;
    _minimized = minimized;
    onChanged();
  }

  void seedRosterFromSession(CallSessionInfo session) {
    if (session.groupMembers.isNotEmpty) {
      _roster = _sanitizeRoster(session.groupMembers);
      return;
    }
    final me = currentUserId;
    final meName = transport.authSession?.currentSession?.displayName ??
        transport.authSession?.currentSession?.username ??
        'Anda';
    final meAvatar = transport.authSession?.currentSession?.avatarData;
    final meColor = transport.authSession?.currentSession?.avatarColor;
    _roster = <CallGroupMember>[
      if (me.isNotEmpty)
        CallGroupMember(
          userId: me,
          displayName: meName,
          avatarData: meAvatar,
          avatarColor: meColor,
          state: 'active',
          isSelf: true,
        ),
      if (session.peerUserId.isNotEmpty && !session.isAdminCall)
        CallGroupMember(
          userId: session.peerUserId,
          displayName: session.peerName,
          avatarData: session.peerAvatarData,
          avatarColor: session.peerAvatarColor,
          state: 'active',
        ),
    ];
  }

  List<CallGroupMember> _sanitizeRoster(List<CallGroupMember> raw) {
    final me = currentUserId;
    final out = <CallGroupMember>[];
    final seen = <String>{};
    for (final m in raw) {
      if (m.userId.isEmpty || m.userId.startsWith('usr_adm') || seen.contains(m.userId)) continue;
      seen.add(m.userId);
      out.add(CallGroupMember(
        userId: m.userId,
        displayName: m.displayName,
        avatarData: m.avatarData,
        avatarColor: m.avatarColor,
        state: m.state,
        isSelf: me.isNotEmpty && m.userId == me,
      ));
    }
    return out;
  }

  List<CallGroupMember> parseRosterList(dynamic rawList) {
    final me = currentUserId;
    if (rawList is! List) return const <CallGroupMember>[];
    return _sanitizeRoster([
      for (final item in rawList)
        if (item is Map) CallGroupMember.fromJson(Map<String, dynamic>.from(item), currentUserId: me),
    ]);
  }

  void applyGroupPayload(CallSessionInfo session, Map<String, dynamic> payload) {
    final gid = (payload['groupSessionId'] ?? payload['sessionId'] ?? session.groupSessionId ?? '').toString().trim();
    final room = (payload['roomName'] ?? session.roomName ?? '').toString().trim();
    final initId = (payload['initiatorId'] ?? session.initiatorId ?? '').toString().trim();
    final parsed = parseRosterList(payload['roster']);
    if (parsed.isNotEmpty) _roster = parsed;
    final rawMode = (payload['mediaType'] ?? payload['media_type'] ?? '').toString().trim().toLowerCase();
    final nextMode = rawMode == 'video'
        ? CallMediaMode.video
        : (rawMode == 'voice' ? CallMediaMode.voice : session.mediaMode);
    onSessionUpdated(session.copyWith(
      mediaMode: nextMode,
      isEventGroup: true,
      groupSessionId: gid.isNotEmpty ? gid : session.groupSessionId,
      roomName: room.isNotEmpty ? room : session.roomName,
      initiatorId: initId.isNotEmpty ? initId : session.initiatorId,
      groupMembers: _roster,
    ));
    onChanged();
  }

  Future<List<EventVolunteerParticipant>> fetchEligibleInvitees(CallSessionInfo? session) async {
    if (session == null || !session.canAddEventParticipants) return const <EventVolunteerParticipant>[];
    final me = currentUserId;
    final all = await transport.fetchEventParticipants(session.eventId);
    return [
      for (final p in all)
        if (p.userId.isNotEmpty && p.userId != me && !p.userId.startsWith('usr_adm') && p.role.toLowerCase() != 'admin')
          p,
    ];
  }

  Future<Map<String, dynamic>?> addParticipant({
    required CallSessionInfo session,
    required EventVolunteerParticipant target,
  }) async {
    final me = currentUserId;
    if (!session.canAddEventParticipants) {
      onError('Panggilan admin/sistem tidak mendukung penambahan peserta.');
      return null;
    }
    if (target.userId.trim().isEmpty || target.userId == me) {
      onError('Tidak dapat menambahkan diri sendiri ke panggilan.');
      return null;
    }
    if (target.userId.startsWith('usr_adm') || target.role.toLowerCase() == 'admin') {
      onError('Admin tidak dapat ditambahkan ke panggilan grup event.');
      return null;
    }
    if (isUserInCall(session, target.userId)) {
      onError('${target.displayName} sudah berada atau sedang dipanggil dalam panggilan ini.');
      return null;
    }
    try {
      final res = await transport.addEventGroupParticipant(
        eventId: session.eventId,
        callId: session.effectiveSessionId,
        targetUserId: target.userId,
        mediaMode: session.mediaMode,
      );
      if (res['groupSessionId'] != null || res['roster'] != null) {
        applyGroupPayload(session, res);
      }
      return res;
    } on Exception catch (err, st) {
      recordHandledError('calls.group_add', err, st);
      onError(extractReadableApiError(err, fallback: 'Gagal menambahkan peserta ke panggilan.'));
      return null;
    }
  }

  Future<Map<String, dynamic>?> joinGroup(CallSessionInfo session) async {
    final gid = session.effectiveSessionId;
    try {
      final res = await transport.joinEventGroupCall(eventId: session.eventId, groupSessionId: gid);
      applyGroupPayload(session, res);
      return res;
    } on Exception catch (err, st) {
      recordHandledError('calls.group_join', err, st);
      onError(extractReadableApiError(err, fallback: 'Gagal bergabung ke panggilan grup.'));
      return null;
    }
  }

  Future<void> leaveGroup(CallSessionInfo session, {String reason = 'left'}) async {
    final gid = session.effectiveSessionId;
    try {
      await transport.leaveEventGroupCall(eventId: session.eventId, groupSessionId: gid, reason: reason);
    } on Exception catch (err) {
      ignoreExpectedCleanup('calls.group_leave', err);
    }
  }

  Future<void> syncBackgroundDaemon({required bool inBackground, required CallSessionInfo? session}) async {
    if (!inBackground || session == null) {
      await rtc.clearOngoingCallNotification();
      return;
    }
    final isVideo = session.mediaMode == CallMediaMode.video;
    final count = _roster.length;
    final title = session.isEventGroup && count >= 2
        ? '${isVideo ? 'Video Call Grup' : 'Voice Call Grup'} ($count peserta)'
        : '${isVideo ? 'Video Call' : 'Voice Call'} ${session.peerName}';
    await rtc.showOngoingCallNotification(
      title: title,
      subtitle: 'Panggilan berjalan di latar belakang, ketuk untuk kembali',
      isVideo: isVideo,
    );
  }

  void reset() {
    _minimized = false;
    _roster = const <CallGroupMember>[];
    unawaited(rtc.clearOngoingCallNotification());
  }
}
