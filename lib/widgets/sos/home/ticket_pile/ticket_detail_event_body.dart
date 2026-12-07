import 'package:flutter/material.dart';

import '../../../../services/audio/incident_audio_player_service.dart';
import '../../../../services/calls/call_models.dart';
import '../../../../theme/app_tokens.dart';
import '../../../map/resolved_location_helper.dart';
import '../../../profile/commensys_avatar.dart';
import '../../../pipeline/laya_triage_status_box.dart';
import '../home_ticket_entry.dart';
import '../home_ticket_media_section.dart';
import 'recommendation_status_badge.dart';
import 'ticket_detail_tactile_button.dart';
import 'ticket_pile_stage_style.dart';
import 'volunteers/ticket_detail_call_picker.dart';
import 'volunteers/ticket_detail_volunteers_section.dart';

class TicketDetailHeaderRow extends StatelessWidget {
  final HomeTicketEntry entry;
  final String? avatarData, avatarColor;
  final String identityKey;
  final VoidCallback onClose;

  const TicketDetailHeaderRow({
    super.key,
    required this.entry,
    required this.identityKey,
    this.avatarData,
    this.avatarColor,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final catColor = entry.isEmergencyTicket ? AppTokens.p1Fill : AppTokens.navyCanvasMid;
    return Row(children: [
      CommensysAvatar(avatarData: avatarData, identityKey: identityKey, avatarColorHex: avatarColor, size: 42, borderWidth: 1.5, borderColor: AppTokens.cardBorderSoft),
      const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(entry.reporterLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 15.5, fontWeight: FontWeight.w800)),
        Text(entry.categoryOnlyLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'Arial', color: catColor, fontSize: 13, fontWeight: FontWeight.w800)),
      ])),
      IconButton(
        key: const Key('home_ticket_detail_close_btn'), onPressed: onClose, tooltip: 'Tutup',
        constraints: const BoxConstraints.tightFor(width: 44, height: 44),
        style: IconButton.styleFrom(backgroundColor: Colors.transparent, foregroundColor: Colors.black, side: BorderSide.none),
        icon: const Icon(Icons.close_rounded, size: 22),
      ),
    ]);
  }
}

class TicketDetailEventBody extends StatelessWidget {
  final HomeTicketEntry entry;
  final IncidentAudioPlayerService? audioPlayer;
  final String? authorizationHeader, callDisabledReason;
  final bool isCalling, isCallDisabled, loadingVolunteers, showReporterActions;
  final List<EventVolunteerParticipant> volunteers;
  final ValueChanged<CallMediaMode>? onStartCall;
  final VoidCallback onSeeProfileTap;
  final ValueChanged<EventVolunteerParticipant>? onTapVolunteer;

  const TicketDetailEventBody({
    super.key,
    required this.entry,
    this.audioPlayer,
    this.authorizationHeader,
    this.callDisabledReason,
    this.isCalling = false,
    this.isCallDisabled = false,
    this.loadingVolunteers = false,
    this.showReporterActions = true,
    this.volunteers = const <EventVolunteerParticipant>[],
    this.onStartCall,
    required this.onSeeProfileTap,
    this.onTapVolunteer,
  });

  String _formatOfficialLocation(String rawName, double lat, double lng) =>
      normalizeDisplayLocationName(rawName, lat, lng);

  Widget _trackingBand(String formattedId, TicketStageStyle stage, String summary, String statusRaw) {
    final isResolved = statusRaw.trim().toLowerCase() == 'resolved';
    final label = isResolved ? 'Selesai' : stage.label;
    final color = isResolved ? const Color(0xFF15803D) : stage.color;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(summary, style: const TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 11.5, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(label, key: const Key('ticket_detail_stage_label'), style: TextStyle(fontFamily: 'Arial', color: color, fontSize: 12.5, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(formattedId, style: const TextStyle(fontFamily: 'monospace', color: AppTokens.navyCanvasTop, fontSize: 13, fontWeight: FontWeight.w800)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final inc = entry.incident, offer = entry.offer, stage = resolveTicketStageStyle(inc.status);
    final summary = [if (offer?.distanceM != null) '~${offer!.distanceM} m', if (offer?.etaMinutes != null) '${offer!.etaMinutes} mnt', formatTicketLocalTime(inc.createdAt)].join(', ');

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _trackingBand(inc.formattedTicketId, stage, summary, inc.status),
          const SizedBox(height: 10),
          Align(alignment: Alignment.centerLeft, child: TicketRecommendationBadgeBar(incident: inc)),
          const SizedBox(height: 12),
          Text(formatCuratedSummary(inc.title), style: const TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 15, fontWeight: FontWeight.w800)),
          if (inc.description.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('"${inc.description}"', style: const TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 12.5, fontStyle: FontStyle.italic, height: 1.35)),
          ],
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Icon(Icons.location_on_rounded, size: 17, color: AppTokens.navyCanvasMid),
              const SizedBox(width: 6),
              Expanded(child: Text(_formatOfficialLocation(inc.locationName, inc.latitude, inc.longitude), style: const TextStyle(fontFamily: 'Arial', color: Color(0xFF334155), fontSize: 12, fontWeight: FontWeight.w500))),
            ],
          ),
          const SizedBox(height: 10),
          HomeTicketMediaSection(incident: inc, audioPlayer: audioPlayer, authorizationHeader: authorizationHeader),
          if (showReporterActions) ...[
            const SizedBox(height: 12),
            TicketDetailCallPicker(
              buttonKey: const Key('ticket_detail_call_btn'), widthFactor: 0.4, isBusy: isCalling,
              isDisabled: isCallDisabled, disabledReason: callDisabledReason, onSelectCallMode: onStartCall,
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: 0.4,
                child: TicketDetailTactileButton(key: const Key('ticket_detail_see_profile_btn'), icon: Icons.person_rounded, label: 'See Profile', onTap: onSeeProfileTap),
              ),
            ),
          ],
          const SizedBox(height: 14),
          const Text('AI Notes', style: TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 15, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          LayaTriageStatusBox(incident: inc, documentStyle: true),
          const SizedBox(height: 14),
          TicketDetailVolunteersSection(volunteers: volunteers, loading: loadingVolunteers, onTapVolunteer: onTapVolunteer ?? (_) {}),
        ],
      ),
    );
  }
}
