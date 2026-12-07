import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../../services/api_client.dart';
import '../../services/audio/incident_audio_player_service.dart';
import '../../services/auth_session_service.dart';
import '../../services/relations/user_relations_controller.dart';
import '../../services/reporter_coherence_controller.dart';
import '../../widgets/alerts/lapis_legit_stripes.dart';
import '../../widgets/sos/home/home_ticket_detail_dialog.dart';
import '../../widgets/sos/home/home_ticket_entry.dart';

Future<List<Incident>> loadMergedAlerts({
  required ApiClient api,
  required AuthSessionService? authSession,
  required String filter,
}) async {
  final auth = authSession?.currentSession?.authorizationHeader ?? '';
  final isVolunteer = authSession?.currentSession?.role == 'volunteer';
  if (filter == 'recommended' && auth.isNotEmpty) {
    final raw = await api.fetchRecommendedIncidents(authorizationHeader: auth);
    return raw.map(Incident.fromMap).toList();
  }
  final raw = (filter == 'tasks' && isVolunteer && auth.isNotEmpty)
      ? await api.fetchVolunteerTasks(authorizationHeader: auth)
      : await api.fetchIncidents(authorizationHeader: auth);
  return raw.map(Incident.fromMap).toList();
}

int _lifecycleRank(Incident i) => switch (i.status) {
      'resolved' || 'cancelled' => 5,
      'accepted' => 4,
      'rejected' => 3,
      'offered' => 2,
      'broadcast' => 1,
      'acknowledged' => 0,
      _ => -1,
    };

String _latestStageTimestamp(Incident i) {
  var latest = '';
  for (final ts in i.stageTimestamps.values) {
    final clean = ts.trim();
    if (clean.compareTo(latest) > 0) latest = clean;
  }
  return latest;
}

Incident _mergeIncidentStates(Incident? existing, Incident candidate) {
  if (existing == null) return candidate;
  final candTs = _latestStageTimestamp(candidate);
  final prevTs = _latestStageTimestamp(existing);
  final candRank = _lifecycleRank(candidate);
  final prevRank = _lifecycleRank(existing);
  final bool candWins;
  if (candTs.isNotEmpty && prevTs.isNotEmpty && candTs != prevTs) {
    candWins = candTs.compareTo(prevTs) > 0;
  } else if (candRank != prevRank) {
    candWins = candRank > prevRank;
  } else {
    candWins = candidate.stageTimestamps.length >= existing.stageTimestamps.length;
  }
  final winner = candWins ? candidate : existing;
  final loser = candWins ? existing : candidate;
  final mergedTimestamps = <String, String>{...loser.stageTimestamps, ...winner.stageTimestamps};
  final winnerIsTerm = winner.status == 'resolved' || winner.status == 'cancelled';
  final merged = winner.copyWith(
    stageTimestamps: mergedTimestamps,
    surveyMatch: winner.surveyMatch ?? loser.surveyMatch,
    recommendedFlag: winner.recommendedFlag ?? loser.recommendedFlag,
    notificationCaptionText: winner.notificationCaptionText ?? loser.notificationCaptionText,
    aiConfidence: winner.aiConfidence ?? loser.aiConfidence,
    aiRationale: winner.aiRationale ?? loser.aiRationale,
    layaAdvice: winner.layaAdvice ?? loser.layaAdvice,
    acceptedBy: winnerIsTerm ? winner.acceptedBy : ((winner.acceptedBy?.trim().isNotEmpty == true) ? winner.acceptedBy : loser.acceptedBy),
    clearAcceptedBy: winnerIsTerm && winner.acceptedBy == null,
    acceptedVolunteers: winnerIsTerm ? winner.acceptedVolunteers : (winner.acceptedVolunteers.isNotEmpty ? winner.acceptedVolunteers : loser.acceptedVolunteers),
  );
  return merged.copyWith(cardStripes: resolveLapisLegitStripeKeys(merged));
}

List<Incident> mergeAndFilterIncidents({
  required List<Incident> serverIncidents,
  required ReporterCoherenceController? coherence,
  required String filter,
  String? currentUserId,
}) {
  final map = <String, Incident>{};
  for (final item in serverIncidents) {
    map[item.id] = _mergeIncidentStates(map[item.id], item);
  }
  for (final item in coherence?.recentIncidents ?? const <Incident>[]) {
    map[item.id] = _mergeIncidentStates(map[item.id], item);
  }
  final list = map.values
      .where((i) => i.status != 'cancelled' && (i.deduplicatedInto ?? '').trim().isEmpty)
      .toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  return switch (filter) {
    'active' => list.where((i) => i.status != 'resolved').toList(),
    'mine' => list.where((i) {
      if (i.status == 'resolved') return false;
      if (currentUserId == null || currentUserId.isEmpty) return i.reporterRef == null;
      return i.reporterRef == currentUserId ||
          i.acceptedBy == currentUserId ||
          i.acceptedVolunteers.contains(currentUserId);
    }).toList(),
    'accepted' => list.where((i) => i.status == 'accepted').toList(),
    'resolved' => list.where((i) => i.status == 'resolved').toList(),
    'recommended' => (list.where((i) => i.isRecommended).toList()
      ..sort((a, b) => b.surveyMatchScore.compareTo(a.surveyMatchScore))),
    _ => list,
  };
}

Future<Map<String, dynamic>> executeAlertTicketDecision({
  required ApiClient api,
  required Incident incident,
  required String action,
  required String authHeader,
  ReporterCoherenceController? coherence,
}) async {
  final res = switch (action) {
    'accept' => await api.acceptAssignment(incidentId: incident.id, authorizationHeader: authHeader),
    'reject' => await api.rejectAssignment(incidentId: incident.id, authorizationHeader: authHeader),
    'cancel' => await api.cancelIncident(incidentId: incident.id, authorizationHeader: authHeader, note: 'Dibatalkan pelapor'),
    'resolve' => await api.resolveIncident(incidentId: incident.id, authorizationHeader: authHeader, note: 'Diselesaikan'),
    _ => <String, dynamic>{},
  };
  final raw = res['incident'] is Map ? Map<String, dynamic>.from(res['incident'] as Map) : res;
  if (action == 'cancel' || raw['purged'] == true || raw['status'] == 'cancelled') {
    coherence?.purgeIncident(incident.id);
    return res;
  }
  if (raw['title'] != null && raw['id'] != null) {
    coherence?.recordLocalIncident(_mergeIncidentStates(incident, Incident.fromMap(raw)));
  } else if (raw['status'] is String) {
    coherence?.recordLocalIncident(_mergeIncidentStates(incident, incident.copyWith(status: raw['status'] as String)));
  }
  return res;
}

Future<void> openAlertsTicketDetailDialog(
  BuildContext context, {
  required Incident incident, ApiClient? api, AuthSessionService? authSession, UserRelationsController? relations,
  List<Incident> allIncidents = const <Incident>[], IncidentAudioPlayerService? audioPlayer, VoidCallback? onOpenMap,
  required Future<void> Function(String action) onDecision,
}) async {
  final session = authSession?.currentSession;
  await showHomeTicketDetailDialog(
    context, entry: HomeTicketEntry(incident: incident), userRole: session?.role ?? 'reporter', currentUserId: session?.userId,
    api: api, authSession: authSession, relations: relations, allIncidents: allIncidents,
    audioPlayer: audioPlayer, authorizationHeader: session?.authorizationHeader, onOpenMap: onOpenMap, onDecision: onDecision,
  );
}
