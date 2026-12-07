import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../../models/incident.dart';
import '../../../../../services/api/api_http_exception.dart';
import '../../../../../services/api_client.dart';
import '../../../../../services/app_error_logger.dart';
import '../../../../../services/calls/call_models.dart';
import '../../../../../services/calls/call_signaling_controller.dart';
import '../../../../../services/relations/user_relations_controller.dart';
import '../../home_ticket_entry.dart';
import '../ticket_reporter_profile_data.dart';

class EventParticipantsState {
  final List<EventVolunteerParticipant> volunteers;
  final Set<String> acceptedIds;
  final bool isActive;
  final bool loading;

  const EventParticipantsState({
    this.volunteers = const <EventVolunteerParticipant>[],
    this.acceptedIds = const <String>{},
    this.isActive = true,
    this.loading = false,
  });
}

const Set<String> _inactiveStatuses = {'resolved', 'rejected', 'cancelled', 'purged'};

String _humanizeVolunteerUid(String uid) {
  final stripped = uid.replaceFirst(RegExp(r'^usr_(vol_)?'), '').replaceAll('_', ' ').replaceAll('.', ' ').trim();
  if (stripped.isEmpty) return 'Relawan';
  return normalizeVolunteerDisplayName(stripped);
}

EventParticipantsState seedEventParticipantsFromEntry(HomeTicketEntry entry) {
  final inc = entry.incident;
  final status = inc.status.trim().toLowerCase();
  final accepted = <String>{...inc.acceptedVolunteers.map((e) => e.trim()).where((e) => e.isNotEmpty)};
  if ((inc.acceptedBy ?? '').trim().isNotEmpty) accepted.add(inc.acceptedBy!.trim());
  return EventParticipantsState(
    volunteers: [for (final uid in accepted) EventVolunteerParticipant(userId: uid, displayName: _humanizeVolunteerUid(uid))],
    acceptedIds: accepted,
    isActive: !_inactiveStatuses.contains(status),
    loading: false,
  );
}

EventParticipantsState? parseWsParticipantsUpdate({
  required Map<String, dynamic> frame,
  required String eventId,
  required EventParticipantsState current,
}) {
  if ((frame['id'] ?? '').toString() != eventId) return null;
  final type = (frame['type'] ?? '').toString();
  if (type == 'incident.resolved' || type == 'incident.cancelled' || type == 'incident.purged') {
    return EventParticipantsState(volunteers: current.volunteers, acceptedIds: current.acceptedIds, isActive: false);
  }
  if (type != 'incident.assignment_accepted' && type != 'incident.assignment_abandoned') return null;
  final profs = (frame['accepted_volunteer_profiles'] as List?) ?? const [];
  final vols = [for (final p in profs) if (p is Map) EventVolunteerParticipant.fromJson(Map<String, dynamic>.from(p))];
  final idsRaw = (frame['accepted_volunteer_ids'] as List?) ?? const [];
  final ids = {for (final x in idsRaw) if ('$x'.trim().isNotEmpty) '$x'.trim()};
  return EventParticipantsState(volunteers: vols, acceptedIds: ids.isNotEmpty ? ids : {for (final v in vols) v.userId}, isActive: current.isActive);
}

Future<EventParticipantsState> fetchEventParticipantsState({
  required Incident incident, required ApiClient? api, required String authHeader,
}) async {
  final fallback = seedEventParticipantsFromEntry(HomeTicketEntry(incident: incident));
  if (api == null) return fallback;
  try {
    final res = await api.fetchEventParticipants(eventId: incident.id, authorizationHeader: authHeader);
    final vols = [for (final item in (res['volunteers'] as List?) ?? const []) if (item is Map) EventVolunteerParticipant.fromJson(Map<String, dynamic>.from(item))];
    final accepted = {for (final x in (res['accepted_volunteer_ids'] as List?) ?? const []) if ('$x'.trim().isNotEmpty) '$x'.trim()};
    final status = (res['status'] ?? incident.status).toString().trim().toLowerCase();
    return EventParticipantsState(volunteers: vols, acceptedIds: accepted.isNotEmpty ? accepted : {for (final v in vols) v.userId}, isActive: res['active'] != false && !_inactiveStatuses.contains(status));
  } on ApiHttpException catch (err) { recordHandledError('TicketParticipants', err); return fallback; } on Exception catch (err) { recordHandledError('TicketParticipants', err); return fallback; }
}

String? resolveCallDisabledReason({
  required Incident incident, required String currentUserId, required String? targetUserId,
  required Set<String> acceptedVolunteerIds, required bool isActive,
  UserRelationsController? relations, bool reporterPairBlocked = false, bool targetBlocked = false,
  Set<String> activeCallUserIds = const <String>{},
}) {
  if (!isActive || _inactiveStatuses.contains(incident.status.trim().toLowerCase())) return 'Panggilan hanya tersedia saat event aktif.';
  final me = currentUserId.trim();
  if (me.isEmpty) return 'Masuk untuk melakukan panggilan.';
  if (targetUserId == null || targetUserId.trim().isEmpty) return 'Pilih peserta di bawah untuk menelepon.';
  final target = targetUserId.trim(), reporter = (incident.reporterRef ?? '').trim();
  if (target == me) return 'Tidak dapat menelepon akun Anda sendiri.';
  if (target.startsWith('usr_adm')) return 'Admin tidak dapat dipanggil dari aplikasi utama.';
  if (activeCallUserIds.contains(target)) return 'Pengguna sedang dalam panggilan aktif bersama Anda.';
  final eventParticipants = {if (reporter.isNotEmpty) reporter, ...acceptedVolunteerIds};
  if (eventParticipants.isNotEmpty && !eventParticipants.contains(target)) {
    return 'Pengguna tidak terdaftar dalam event ini.';
  }
  final blockedByViewer = reporterPairBlocked ||
      targetBlocked ||
      (relations?.isAnyCallBlockedByMe(target, eventId: incident.id) ?? false);
  if (blockedByViewer) return 'Anda memblokir panggilan dengan pengguna ini.';
  return null;
}

TicketReporterProfileData buildVolunteerProfileData(
  EventVolunteerParticipant v, {
  required String currentUserId,
  String? eventId,
  UserRelationsController? relations,
}) {
  final isSelf = v.userId == currentUserId.trim();
  final muted = !isSelf && (relations?.isMuted(v.userId) ?? v.isMutedByMe);
  final blkMe = !isSelf && (relations?.isCallBlockedByMe(v.userId) ?? v.isCallBlockedByMe);
  final evBlkMe = !isSelf &&
      ((eventId != null && eventId.isNotEmpty ? relations?.isEventCallBlockedByMe(v.userId, eventId) : null) ??
          v.isEventCallBlockedByMe);
  return TicketReporterProfileData(
    identityKey: v.userId,
    userId: v.userId,
    displayName: normalizeVolunteerDisplayName(v.displayName),
    avatarData: v.avatarData,
    avatarColor: v.avatarColor,
    joinedAt: v.joinedAt,
    bio: v.bio,
    profession: v.profession,
    interestText: v.interestText,
    lastEventTitle: v.lastEventTitle,
    lastEventCompletedAt: v.lastEventCompletedAt,
    linkedin: v.linkedin,
    instagram: v.instagram,
    facebook: v.facebook,
    requestTicketCount: v.requestTicketCount,
    volunteeringDoneCount: v.volunteeringDoneCount,
    isSelf: isSelf,
    isMutedByMe: muted,
    isCallBlockedByMe: blkMe,
    isEventCallBlockedByMe: evBlkMe,
  );
}

Future<bool> dispatchEventParticipantCall(
  BuildContext context, {
  required CallSignalingController? calls,
  required Future<bool> Function(CallMediaMode mode, String targetUserId)? onStartCall,
  required CallMediaMode mode,
  required Incident incident,
  required String targetUserId,
  required String targetName,
  String? targetAvatarData,
  String? targetAvatarColor,
}) async {
  if (onStartCall != null) return onStartCall(mode, targetUserId);
  if (calls == null) return false;
  return calls.startOutgoingCall(
    eventId: incident.id, targetUserId: targetUserId, targetName: targetName,
    targetAvatarData: targetAvatarData, targetAvatarColor: targetAvatarColor,
    eventTitle: incident.title, mediaMode: mode,
  );
}
