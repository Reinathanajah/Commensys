import 'package:flutter/material.dart';

import '../../../../../models/incident.dart';
import '../../../../../services/audio/incident_audio_player_service.dart';
import '../../../../../services/calls/call_models.dart';
import '../../../../../services/relations/user_relations_controller.dart';
import '../../home_ticket_detail_actions.dart';
import '../../home_ticket_entry.dart';
import '../ticket_detail_event_body.dart';
import '../ticket_reporter_profile_data.dart';
import '../ticket_reporter_profile_view.dart';
import 'ticket_detail_participants_loader.dart';

typedef CallActionCallback = Future<void> Function(
  CallMediaMode mode, {
  required String targetUserId,
  required String targetName,
  String? avatarData,
  String? avatarColor,
});

Widget buildTicketDetailEventPane({
  required HomeTicketEntry entry,
  required String userRole,
  required String viewerId,
  required String? authorizationHeader,
  required IncidentAudioPlayerService? audioPlayer,
  required TicketReporterProfileData profile,
  required EventParticipantsState participants,
  required UserRelationsController? relations,
  required bool busy,
  required bool calling,
  bool hasOtherActiveAccepted = false,
  Set<String> activeCallUserIds = const <String>{},
  required CallActionCallback onCallParticipant,
  required VoidCallback onOpenReporterProfile,
  required ValueChanged<EventVolunteerParticipant> onOpenVolunteerProfile,
  required VoidCallback onClose,
  required Future<void> Function(String action)? onDecision,
  required VoidCallback? onOpenMap,
}) {
  final rawRep = entry.incident.reporterRef?.trim() ?? '';
  final repId = rawRep.isNotEmpty ? rawRep : (profile.userId?.trim() ?? '');
  final isOwnReporterProfile = (viewerId.isNotEmpty && repId.isNotEmpty && viewerId == repId) || profile.isSelf;
  final String? mainTargetId = isOwnReporterProfile ? null : (repId.isEmpty ? null : repId);
  final String mainTargetName = profile.displayName;
  final mainCallErr = resolveCallDisabledReason(
    incident: entry.incident, currentUserId: viewerId, targetUserId: mainTargetId,
    acceptedVolunteerIds: participants.acceptedIds, isActive: participants.isActive,
    relations: relations, reporterPairBlocked: mainTargetId == repId && profile.isCallBlocked,
    activeCallUserIds: activeCallUserIds,
  );
  return Column(
    key: const ValueKey<String>('ticket_detail_event_view'),
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TicketDetailHeaderRow(entry: entry, identityKey: profile.identityKey, avatarData: profile.avatarData, avatarColor: profile.avatarColor, onClose: onClose),
      const SizedBox(height: 10),
      Flexible(
        child: TicketDetailEventBody(
          entry: entry, audioPlayer: audioPlayer, authorizationHeader: authorizationHeader,
          isCalling: calling, isCallDisabled: mainCallErr != null, callDisabledReason: mainCallErr,
          showReporterActions: !isOwnReporterProfile,
          loadingVolunteers: participants.loading, volunteers: participants.volunteers,
          onStartCall: mainTargetId == null
              ? null
              : (m) => onCallParticipant(
                    m,
                    targetUserId: mainTargetId,
                    targetName: mainTargetName,
                    avatarData: profile.avatarData,
                    avatarColor: profile.avatarColor,
                  ),
          onSeeProfileTap: onOpenReporterProfile,
          onTapVolunteer: onOpenVolunteerProfile,
        ),
      ),
      const SizedBox(height: 12),
      HomeTicketDetailActions(
        entry: entry, userRole: userRole, currentUserId: viewerId.isEmpty ? null : viewerId,
        isBusy: busy, hasOtherActiveAccepted: hasOtherActiveAccepted, acceptedUserIds: participants.acceptedIds,
        onDecision: onDecision, onOpenMap: onOpenMap,
      ),
    ],
  );
}

Widget buildTicketDetailProfilePane({
  required Incident incident,
  required String viewerId,
  required TicketReporterProfileData reporterProfile,
  required EventVolunteerParticipant? selectedVolunteer,
  required EventParticipantsState participants,
  required UserRelationsController? relations,
  required bool canManageRelations,
  required bool savingMute,
  required bool savingEventBlock,
  required bool savingBlock,
  required bool calling,
  Set<String> activeCallUserIds = const <String>{},
  required Future<void> Function({required bool isMute, required bool next}) onToggleRelation,
  required Future<void> Function(bool next) onToggleEventCallBlock,
  required CallActionCallback onCallParticipant,
  required VoidCallback onBackFromReporter,
  required VoidCallback onBackFromVolunteer,
}) {
  if (selectedVolunteer != null) {
    final isSelfVolunteer = viewerId.trim().isNotEmpty && selectedVolunteer.userId.trim() == viewerId.trim();
    final volProfile = buildVolunteerProfileData(
      selectedVolunteer,
      currentUserId: viewerId,
      eventId: incident.id,
      relations: relations,
    );
    final volErr = resolveCallDisabledReason(
      incident: incident, currentUserId: viewerId, targetUserId: selectedVolunteer.userId,
      acceptedVolunteerIds: participants.acceptedIds, isActive: participants.isActive, relations: relations,
      targetBlocked: volProfile.isCallBlocked,
      activeCallUserIds: activeCallUserIds,
    );
    return TicketReporterProfileView(
      key: const ValueKey<String>('ticket_detail_volunteer_profile_view'),
      profile: volProfile,
      canManageRelations: canManageRelations,
      showRelationToggles: !isSelfVolunteer,
      showHideEventToggle: false,
      showEventCallBlockToggle: true,
      isSavingMute: savingMute,
      isSavingEventBlock: savingEventBlock,
      isSavingBlock: savingBlock,
      showCallControls: !isSelfVolunteer,
      isCalling: calling,
      isCallDisabled: volErr != null,
      callDisabledReason: volErr,
      onMuteChanged: (v) => onToggleRelation(isMute: true, next: v),
      onEventCallBlockChanged: onToggleEventCallBlock,
      onBlockCallChanged: (v) => onToggleRelation(isMute: false, next: v),
      onSelectCallMode: (m) => onCallParticipant(
        m,
        targetUserId: selectedVolunteer.userId, targetName: selectedVolunteer.displayName,
        avatarData: selectedVolunteer.avatarData, avatarColor: selectedVolunteer.avatarColor,
      ),
      onBack: onBackFromVolunteer,
    );
  }
  final rawRep = incident.reporterRef?.trim() ?? '';
  final repId = rawRep.isNotEmpty ? rawRep : (reporterProfile.userId?.trim() ?? '');
  final isOwnReporter = (viewerId.trim().isNotEmpty && repId.isNotEmpty && viewerId.trim() == repId) || reporterProfile.isSelf;
  final repErr = resolveCallDisabledReason(
    incident: incident, currentUserId: viewerId, targetUserId: repId.isEmpty ? null : repId,
    acceptedVolunteerIds: participants.acceptedIds, isActive: participants.isActive, relations: relations,
    reporterPairBlocked: reporterProfile.isCallBlocked,
    activeCallUserIds: activeCallUserIds,
  );
  return TicketReporterProfileView(
    key: const ValueKey<String>('ticket_detail_profile_view'),
    profile: reporterProfile,
    canManageRelations: canManageRelations,
    showRelationToggles: !isOwnReporter,
    showHideEventToggle: true,
    showEventCallBlockToggle: true,
    isSavingMute: savingMute,
    isSavingEventBlock: savingEventBlock,
    isSavingBlock: savingBlock,
    showCallControls: !isOwnReporter && repId.isNotEmpty,
    isCalling: calling,
    isCallDisabled: repErr != null,
    callDisabledReason: repErr,
    onMuteChanged: (v) => onToggleRelation(isMute: true, next: v),
    onEventCallBlockChanged: onToggleEventCallBlock,
    onBlockCallChanged: (v) => onToggleRelation(isMute: false, next: v),
    onSelectCallMode: repId.isEmpty
        ? null
        : (m) => onCallParticipant(
              m,
              targetUserId: repId, targetName: reporterProfile.displayName,
              avatarData: reporterProfile.avatarData, avatarColor: reporterProfile.avatarColor,
            ),
    onBack: onBackFromReporter,
  );
}
