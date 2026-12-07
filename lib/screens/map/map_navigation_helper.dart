import 'package:flutter/material.dart';
import '../../models/incident.dart';
import '../../services/api_client.dart';
import '../../services/audio/incident_audio_player_service.dart';
import '../../services/auth_session_service.dart';
import '../../services/location/responder_tracker_controller.dart';
import '../../services/relations/user_relations_controller.dart';
import '../../services/reporter_coherence_controller.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/map/animated_route_polyline.dart';
import '../../widgets/map/osm_avatar_pin.dart';
import '../../widgets/sos/home/home_ticket_detail_dialog.dart';
import '../../widgets/sos/home/home_ticket_entry.dart';
import '../alerts/alerts_data_helper.dart';
MapAvatarInfo? resolveSelfMapAvatar(AuthSessionService? authSession) {
  final session = authSession?.currentSession;
  if (session == null) return null;
  return (
    avatarData: session.avatarData,
    avatarColor: session.avatarColor,
    identityKey: session.userId.isNotEmpty ? session.userId : session.username,
  );
}
PreferredSizeWidget buildMapTopBar({
  required VoidCallback onRecenterPin,
  required VoidCallback? onRefresh,
  required double refreshTurns,
  required bool reducedMotion,
}) => AppBar(
  backgroundColor: AppTokens.navyCanvasTop,
  foregroundColor: Colors.white,
  elevation: 0,
  title: const Text('Peta', style: TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
  actions: [
    IconButton(
      key: const Key('map_recenter_pin_btn'),
      tooltip: 'Kembali ke posisi asal',
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      style: IconButton.styleFrom(backgroundColor: Colors.transparent, shape: const CircleBorder()),
      onPressed: onRecenterPin,
      icon: const Icon(Icons.location_pin, color: Colors.white, size: 22),
    ),
    IconButton(
      key: const Key('map_refresh_btn'),
      tooltip: 'Segarkan peta & laporan',
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      style: IconButton.styleFrom(backgroundColor: Colors.transparent, shape: const CircleBorder()),
      onPressed: onRefresh,
      icon: AnimatedRotation(
        turns: refreshTurns,
        duration: reducedMotion ? Duration.zero : const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
        child: const Icon(Icons.refresh_rounded, color: Colors.white, size: 22),
      ),
    ),
  ],
);
void openMapTicketDetailModal({
  required BuildContext context, required Incident incident, ApiClient? api, AuthSessionService? authSession,
  IncidentAudioPlayerService? audioPlayer, ResponderTrackerController? responderTracker, UserRelationsController? relations,
  ReporterCoherenceController? coherence,
  List<Incident> allIncidents = const <Incident>[], Map<String, MapAvatarInfo> directoryAvatars = const {}, required Future<void> Function() onRefreshIncidents,
}) {
  final session = authSession?.currentSession, auth = session?.authorizationHeader ?? '';
  final canTrack = incident.status == 'accepted' && (isUserRegisteredOnIncident(incident, session?.userId) || session?.role == 'admin');
  if (responderTracker != null && canTrack) responderTracker.start(incident.id);
  final ref = incident.reporterRef?.trim() ?? '', nameKey = incident.reporterName.trim().toLowerCase();
  final poster = (ref.isNotEmpty ? directoryAvatars[ref] : null) ?? (nameKey.isNotEmpty ? directoryAvatars[nameKey] : null);
  showHomeTicketDetailDialog(
    context, entry: HomeTicketEntry(incident: incident), userRole: session?.role ?? 'reporter', currentUserId: session?.userId,
    api: api, authSession: authSession, audioPlayer: audioPlayer, relations: relations, allIncidents: allIncidents,
    posterAvatarData: poster?.avatarData, posterAvatarColor: poster?.avatarColor, authorizationHeader: session?.authorizationHeader,
    onDecision: (api == null || auth.isEmpty) ? null : (action) async {
      final res = await executeAlertTicketDecision(api: api, incident: incident, action: action, authHeader: auth, coherence: coherence);
      await onRefreshIncidents();
      if (action == 'cancel' || action == 'resolve') {
        final raw = res['incident'] is Map ? Map<String, dynamic>.from(res['incident'] as Map) : res;
        final snap = action == 'resolve' ? incident.copyWith(status: raw['status'] as String? ?? 'resolved') : null;
        coherence?.notifyTerminalOutcome(incidentId: incident.id, eventTitle: incident.title, isCancelled: action == 'cancel', incidentSnapshot: snap);
      }
    },
  );
}
