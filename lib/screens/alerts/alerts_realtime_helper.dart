import '../../models/incident.dart';
import '../../services/coherence/pipeline_event_merger.dart';
import '../../services/reporter_coherence_controller.dart';

bool isPurgedWsFrame(Map<String, dynamic> frame) {
  final type = frame['type'] as String? ?? '';
  return type == 'incident.purged' ||
      frame['purged'] == true ||
      frame['purged_by_admin'] == true ||
      frame['purged_by_reporter'] == true ||
      frame['status'] == 'cancelled';
}

const List<String> _alertDeltaPresenceKeys = [
  'status', 'stage_timestamps', 'ai_category', 'urgency',
  'needs_review', 'offered_to', 'accepted_by', 'accepted_volunteer_ids',
];

bool _hasAlertDelta(String type, Map<String, dynamic> norm) {
  if (type == 'incident.cluster_split') return true;
  if (norm.containsKey('cluster_id') || norm.containsKey('deduplicated_into')) return true;
  return _alertDeltaPresenceKeys.any((k) => norm[k] != null);
}

/// Applies WS deltas to the local alerts list in-place, returning true only when a REST sync is required.
bool applyWsFrameToAlertList({
  required List<Incident> serverIncidents,
  required Map<String, dynamic> frame,
  required ReporterCoherenceController? coherence,
}) {
  final type = frame['type'] as String? ?? '';
  if (type == 'user.relation_updated' || type == 'queue.refresh') return true;
  if (!type.startsWith('incident.')) return false;

  final norm = normalizeIncidentWsFrame(frame);
  final id = (norm['id'] ?? '').toString().trim();
  if (id.isEmpty) return true;

  if (isPurgedWsFrame(norm)) {
    serverIncidents.removeWhere((item) => item.id == id);
    coherence?.purgeIncident(id);
    return false;
  }

  final idx = serverIncidents.indexWhere((item) => item.id == id);
  if (idx < 0 || !_hasAlertDelta(type, norm)) return true;

  serverIncidents[idx] = mergePipelineEvent(serverIncidents[idx], norm);
  return false;
}

/// Applies a REST decision result in-place (purge on cancel; immediate updated status on resolve/accept).
void applyDecisionResultToAlertList({
  required List<Incident> serverIncidents,
  required Incident target,
  required String action,
  required Map<String, dynamic> response,
  required ReporterCoherenceController? coherence,
}) {
  if (action == 'cancel' || response['purged'] == true || response['status'] == 'cancelled') {
    serverIncidents.removeWhere((item) => item.id == target.id);
    coherence?.purgeIncident(target.id);
    return;
  }
  final raw = response['incident'] is Map ? Map<String, dynamic>.from(response['incident'] as Map) : response;
  final updated = (raw['title'] != null && raw['id'] != null)
      ? mergePipelineEvent(target, raw)
      : mergePipelineEvent(target, {...raw, 'id': target.id, if (action == 'resolve') 'status': raw['status'] ?? 'resolved'});
  final idx = serverIncidents.indexWhere((item) => item.id == target.id);
  if (idx >= 0) {
    serverIncidents[idx] = updated;
  } else {
    serverIncidents.insert(0, updated);
  }
  coherence?.recordLocalIncident(updated);
}
