import '../../models/incident.dart';

const Map<String, int> _statusRank = {
  'queued_offline': 0, 'acknowledged': 1, 'triaged': 2, 'broadcast': 3,
  'offered': 4, 'accepted': 5, 'resolved': 6, 'cancelled': 6,
};

const Set<String> _authoritativeStatusEvents = {
  'incident.status_adjusted',
  'incident.assignment_abandoned',
  'incident.assignment_rejected',
  'incident.updated',
};

Map<String, dynamic> normalizeIncidentWsFrame(Map<String, dynamic> raw) {
  final nested = raw['incident'];
  if (nested is! Map) return raw;
  return <String, dynamic>{...Map<String, dynamic>.from(nested), ...raw};
}

String _priorityStripeForUrgency(String urgency) => switch (urgency.trim().toUpperCase()) {
      'P1' || 'EMERGENCY' || 'CRITICAL' => 'darurat',
      'P2' || 'URGENT' || 'MODERATE' || 'HIGH' => 'moderate',
      'P3' || 'NORMAL' || 'MEDIUM' => 'normal',
      _ => 'lainnya',
    };

String _latestTsFromMap(Map<String, String> ts) {
  var latest = '';
  for (final v in ts.values) {
    final s = v.trim();
    if (s.compareTo(latest) > 0) latest = s;
  }
  return latest;
}

String _latestTsFromRaw(dynamic raw) {
  if (raw is! Map) return '';
  var latest = '';
  raw.forEach((_, v) {
    final s = (v ?? '').toString().trim();
    if (s.compareTo(latest) > 0) latest = s;
  });
  return latest;
}

String _resolveMonotonicStatus(
  String current,
  String? incoming,
  Map<String, dynamic> event,
  Map<String, String> existingTimestamps,
  dynamic incomingTimestamps,
) {
  if (incoming == null || incoming.isEmpty || incoming == current) return current;
  final type = event['type'] as String?;
  if (type != null && _authoritativeStatusEvents.contains(type)) return incoming;
  if (type == null) {
    final curTs = _latestTsFromMap(existingTimestamps);
    final incTs = _latestTsFromRaw(incomingTimestamps);
    if (curTs.isNotEmpty && incTs.isNotEmpty && incTs.compareTo(curTs) > 0) return incoming;
  }
  final currentRank = _statusRank[current];
  final incomingRank = _statusRank[incoming];
  return (currentRank != null && incomingRank != null && incomingRank < currentRank) ? current : incoming;
}

Map<String, String> _mergeStageTimestamps(Map<String, String> existing, dynamic rawTimestamps) {
  final next = <String, String>{...existing};
  if (rawTimestamps is Map) {
    rawTimestamps.forEach((key, value) {
      if (value != null) next[key.toString()] = value.toString();
    });
  }
  return next;
}

List<Map<String, dynamic>> _mergeMapList(dynamic raw, List<Map<String, dynamic>> fallback) => raw is List
    ? raw.whereType<Map<dynamic, dynamic>>().map((item) => Map<String, dynamic>.from(item)).toList()
    : fallback;

Map<String, dynamic>? _mergeMapField(dynamic raw, Map<String, dynamic>? fallback) =>
    raw is Map ? Map<String, dynamic>.from(raw) : fallback;

List<String> _mergeVolunteerRefs(
  dynamic primary,
  dynamic secondary, {
  required bool isTerminal,
  required List<String> fallback,
}) {
  final raw = primary ?? secondary;
  if (raw is List) return raw.map((e) => e.toString()).toList();
  return isTerminal ? const <String>[] : fallback;
}

String _strEventReq(Map<String, dynamic> ev, String key, String fallback) =>
    (ev[key] as String?) ?? fallback;

String? _strEventOpt(Map<String, dynamic> ev, String key, String? fallback) =>
    (ev[key] as String?) ?? fallback;

List<String> _resolveNextStripes(
  Map<String, dynamic> event,
  Incident existing,
  String nextStatus,
  String nextUrgency,
  Map<String, dynamic>? surveyMatch,
) {
  if (nextStatus == 'resolved') return const ['resolved'];
  final hasExplicitStripes = event['card_stripes'] is List;
  final incomingStripes = hasExplicitStripes
      ? (event['card_stripes'] as List).map((e) => e.toString()).toList()
      : existing.cardStripes;
  final urgencyChanged = event['urgency'] is String && (event['urgency'] as String).trim().isNotEmpty;
  return _syncCardStripes(
    incomingStripes,
    existing.cardStripes,
    nextStatus,
    surveyMatch,
    overridePriority: (!hasExplicitStripes && urgencyChanged) ? _priorityStripeForUrgency(nextUrgency) : null,
  );
}

Incident mergePipelineEvent(Incident existing, Map<String, dynamic> rawEvent) {
  final event = normalizeIncidentWsFrame(rawEvent);
  final pipelineMap = _mergeMapField(event['pipeline'], null);
  final rawTimestamps = event['stage_timestamps'] ?? pipelineMap?['stage_timestamps'];
  final rawStages = event['stages'] ?? pipelineMap?['stages'];
  final nextStatus = _resolveMonotonicStatus(
    existing.status,
    event['status'] as String?,
    event,
    existing.stageTimestamps,
    rawTimestamps,
  );
  final nextUrgency = _strEventReq(event, 'urgency', existing.urgency);
  final isTerm = nextStatus == 'resolved' || nextStatus == 'cancelled';
  final surveyMatch = _mergeMapField(event['survey_match'], existing.surveyMatch);
  final clearAcc = isTerm
      ? (event['accepted_by'] == null)
      : (event.containsKey('accepted_by') && event['accepted_by'] == null);
  final isSplit = event['type'] == 'incident.cluster_split';
  final clearCluster = isSplit || (event.containsKey('cluster_id') && event['cluster_id'] == null);
  final clearDedup = event.containsKey('deduplicated_into') && event['deduplicated_into'] == null;
  return existing.copyWith(
    status: nextStatus,
    urgency: nextUrgency,
    category: _strEventReq(event, 'category', existing.category),
    clusterId: clearCluster ? null : _strEventOpt(event, 'cluster_id', existing.clusterId),
    clearClusterId: clearCluster,
    deduplicatedInto: clearDedup ? null : _strEventOpt(event, 'deduplicated_into', existing.deduplicatedInto),
    clearDeduplicatedInto: clearDedup,
    needsReview: (event['needs_review'] as bool?) ?? existing.needsReview,
    acceptedBy: event['accepted_by'] as String?,
    clearAcceptedBy: clearAcc,
    acceptedVolunteers: _mergeVolunteerRefs(
      event['accepted_volunteer_ids'],
      event['accepted_volunteers'],
      isTerminal: isTerm,
      fallback: existing.acceptedVolunteers,
    ),
    offeredTo: _strEventOpt(event, 'offered_to', existing.offeredTo),
    offeredVolunteers: _mergeVolunteerRefs(
      event['offered_to_list'],
      event['offered_volunteers'],
      isTerminal: isTerm,
      fallback: existing.offeredVolunteers,
    ),
    stageTimestamps: _mergeStageTimestamps(existing.stageTimestamps, rawTimestamps),
    pipelineStages: _mergeMapList(rawStages, existing.pipelineStages),
    triageStatus: _strEventReq(event, 'triage_status', existing.triageStatus),
    aiCategory: _strEventOpt(event, 'ai_category', existing.aiCategory),
    aiConfidence: (event['ai_confidence'] as num?)?.toDouble() ?? existing.aiConfidence,
    aiSuggestedUrgency: _strEventOpt(event, 'ai_suggested_urgency', existing.aiSuggestedUrgency),
    aiRationale: _strEventOpt(event, 'ai_rationale', existing.aiRationale),
    aiModelVersion: _strEventOpt(event, 'ai_model_version', existing.aiModelVersion),
    aiProvider: _strEventOpt(event, 'ai_provider', existing.aiProvider),
    layaAdvice: _mergeMapField(event['laya_advice'], existing.layaAdvice),
    surveyMatch: surveyMatch,
    recommendedFlag: (event['recommended'] as bool?) ?? existing.recommendedFlag,
    notificationCaptionText: _strEventOpt(event, 'notification_caption', existing.notificationCaptionText),
    cardStripes: _resolveNextStripes(event, existing, nextStatus, nextUrgency, surveyMatch),
  );
}

List<String> _syncCardStripes(
  List<String> incoming,
  List<String> prior,
  String status,
  Map<String, dynamic>? match, {
  String? overridePriority,
}) {
  const prioKeys = {'darurat', 'moderate', 'normal', 'lainnya'};
  final prio = overridePriority ??
      incoming.firstWhere(prioKeys.contains, orElse: () => prior.firstWhere(prioKeys.contains, orElse: () => 'lainnya'));
  final recScore = (match?['score'] as num?)?.toDouble();
  final rec = (recScore != null && recScore > 0.40 && match?['excluded_by_preference'] != true) ||
      (match == null && (incoming.contains('recommended') || prior.contains('recommended')));
  return [prio, if (rec) 'recommended', if (status == 'accepted') 'accepted'];
}

const Set<String> _terminalReporterStatuses = {'resolved', 'closed', 'cancelled', 'archived'};

Incident? findActiveReporterBroadcast(List<Incident> incidents, String? currentUserId) {
  final byId = <String, Incident>{for (final item in incidents) item.id: item};
  for (final item in incidents) {
    if (currentUserId != null && item.reporterRef != currentUserId) {
      continue;
    }
    final dedupId = item.deduplicatedInto?.trim();
    if (dedupId != null && dedupId.isNotEmpty) {
      final primary = byId[dedupId];
      if (primary != null && !_terminalReporterStatuses.contains(primary.status.toLowerCase())) {
        return primary;
      }
      continue;
    }
    if (!_terminalReporterStatuses.contains(item.status.toLowerCase())) {
      return item;
    }
  }
  return null;
}

void assertNoActiveReporterBroadcast(
  List<Incident> incidents,
  String? currentUserId,
  String label,
) {
  final active = findActiveReporterBroadcast(incidents, currentUserId);
  if (active != null) {
    throw StateError(
      'Anda sudah memiliki $label aktif (${active.id}). Selesaikan terlebih dahulu sebelum membuat $label baru.',
    );
  }
}

Incident replayBufferedPipelineEvents(
  Incident incident,
  Map<String, List<Map<String, dynamic>>> pendingEvents,
) {
  final queued = pendingEvents.remove(incident.id);
  if (queued == null || queued.isEmpty) return incident;
  var current = incident;
  for (final event in queued) {
    current = mergePipelineEvent(current, event);
  }
  return current;
}
