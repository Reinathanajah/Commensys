import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/alerts/alerts_data_helper.dart';
import 'package:commencys/screens/alerts/alerts_realtime_helper.dart';
import 'package:commencys/screens/map/routing/map_route_resolution.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/coherence/pipeline_event_merger.dart';
import 'package:commencys/services/notifications/widget_notification_models.dart';
import 'package:flutter_test/flutter_test.dart';

Incident _sampleIncident({
  String id = 'INC-EGRESS-1',
  String status = 'broadcast',
  String urgency = 'P3',
  String? clusterId,
  String? deduplicatedInto,
  bool needsReview = true,
  List<String> cardStripes = const ['normal'],
  Map<String, String> stageTimestamps = const {'acknowledged': '2026-11-28T01:00:00Z', 'broadcast': '2026-11-28T01:01:00Z'},
}) =>
    Incident(
      id: id,
      title: 'Laporan Uji Egress',
      description: 'Kabel listrik kendor',
      category: 'facility',
      urgency: urgency,
      status: status,
      latitude: -6.362,
      longitude: 106.827,
      createdAt: DateTime.utc(2026, 11, 28, 1, 0),
      clusterId: clusterId,
      deduplicatedInto: deduplicatedInto,
      needsReview: needsReview,
      cardStripes: cardStripes,
      stageTimestamps: stageTimestamps,
      reporterRef: 'usr_rep_1',
    );

void main() {
  test('Admin status downgrade, reopen, and volunteer abandon apply authoritatively while stale forward frames stay monotonic', () {
    final active = _sampleIncident(status: 'broadcast');
    final downgraded = mergePipelineEvent(active, {
      'type': 'incident.status_adjusted',
      'id': active.id,
      'status': 'acknowledged',
    });
    expect(downgraded.status, 'acknowledged');

    final resolved = _sampleIncident(status: 'resolved', cardStripes: const ['resolved']);
    final reopened = mergePipelineEvent(resolved, {
      'type': 'incident.status_adjusted',
      'id': resolved.id,
      'status': 'broadcast',
      'urgency': 'P2',
    });
    expect(reopened.status, 'broadcast');
    expect(reopened.cardStripes, contains('moderate'));

    final accepted = _sampleIncident(status: 'accepted', cardStripes: const ['normal', 'accepted']);
    final abandoned = mergePipelineEvent(accepted, {
      'type': 'incident.assignment_abandoned',
      'id': accepted.id,
      'status': 'broadcast',
      'accepted_by': null,
      'accepted_volunteer_ids': const <String>[],
    });
    expect(abandoned.status, 'broadcast');
    expect(abandoned.acceptedBy, isNull);
    expect(abandoned.acceptedVolunteers, isEmpty);

    final staleForward = mergePipelineEvent(accepted, {
      'type': 'incident.acknowledged',
      'id': accepted.id,
      'status': 'acknowledged',
    });
    expect(staleForward.status, 'accepted');
  });

  test('Admin level/triage correction recomputes Lapis Legit priority stripe even without card_stripes in WS delta', () {
    final base = _sampleIncident(urgency: 'P3', needsReview: true, cardStripes: const ['normal']);
    final corrected = mergePipelineEvent(base, {
      'type': 'incident.corrected',
      'id': base.id,
      'urgency': 'P1',
      'triage_status': 'reviewed',
      'needs_review': false,
    });
    expect(corrected.urgency, 'P1');
    expect(corrected.triageStatus, 'reviewed');
    expect(corrected.needsReview, isFalse);
    expect(corrected.cardStripes, contains('darurat'));
  });

  test('DBSCAN split and deduplicate frames unwrap nested incident payloads and hide merged duplicates in Alerts and Map', () {
    final primary = _sampleIncident(id: 'INC-P1', clusterId: 'CL-1');
    final duplicate = _sampleIncident(id: 'INC-D2', clusterId: 'CL-1');
    final list = <Incident>[primary, duplicate];

    final needsSyncSplit = applyWsFrameToAlertList(
      serverIncidents: list,
      frame: {
        'type': 'incident.updated',
        'incident': {'id': 'INC-D2', 'status': 'broadcast', 'cluster_id': null},
      },
      coherence: null,
    );
    expect(needsSyncSplit, isFalse);
    expect(list[1].clusterId, isNull);

    final needsSyncDedup = applyWsFrameToAlertList(
      serverIncidents: list,
      frame: {
        'type': 'incident.updated',
        'incident': {'id': 'INC-D2', 'status': 'broadcast', 'deduplicated_into': 'INC-P1'},
      },
      coherence: null,
    );
    expect(needsSyncDedup, isFalse);
    expect(list[1].deduplicatedInto, 'INC-P1');

    final filteredAlerts = mergeAndFilterIncidents(
      serverIncidents: list,
      coherence: null,
      filter: 'active',
    );
    expect(filteredAlerts.map((e) => e.id), ['INC-P1']);

    final mapEntities = resolveMapEntities(
      liveLocation: null,
      localPoint: null,
      coherenceIncidents: list,
      fallbackIncidents: const [],
      relations: null,
      userId: 'usr_vol_1',
      selectedIncidentId: null,
    );
    expect(mapEntities.activeTickets.map((e) => e.id), ['INC-P1']);
  });

  test('Fresh server status downgrade wins over stale higher-rank copy when stage timestamp is newer', () {
    final freshServer = _sampleIncident(
      id: 'INC-DOWN',
      status: 'acknowledged',
      stageTimestamps: const {
        'acknowledged': '2026-11-28T02:05:00Z',
        'broadcast': '2026-11-28T01:01:00Z',
      },
    );
    final staleHigher = _sampleIncident(
      id: 'INC-DOWN',
      status: 'broadcast',
      stageTimestamps: const {
        'acknowledged': '2026-11-28T01:00:00Z',
        'broadcast': '2026-11-28T01:01:00Z',
      },
    );
    final merged = mergeAndFilterIncidents(
      serverIncidents: [freshServer, staleHigher],
      coherence: null,
      filter: 'all',
    );
    expect(merged.single.status, 'acknowledged');
  });

  test('Admin notification WS frame preserves monotonic queue_seq for widget deduplication', () {
    const repSession = AuthSession(
      accessToken: 'tok_rep',
      userId: 'usr_rep_1',
      username: 'wahibjosh',
      displayName: 'Wahib Josh',
      role: 'reporter',
      roleOrDefault: 'reporter',
      verified: true,
    );
    final msg = WidgetNotificationMessage.fromRealtimeFrame({
      'type': 'incident.corrected',
      'id': 'INC-EGRESS-1',
      'title': 'Laporan Uji Egress',
      'reporter_ref': 'usr_rep_1',
      'status': 'broadcast',
      'queue_seq': 19,
      'admin_notification': {
        'id': 'sys:admin_triage_updated:INC-EGRESS-1:1',
        'kind': 'admin_triage_updated',
        'event_title': 'Laporan Uji Egress',
        'new_value': 'P1',
        'previous_status': 'broadcast',
        'reason': 'Eskalasi darurat',
        'queue_seq': 19,
      },
    }, repSession);
    expect(msg, isNotNull);
    expect(msg!.queueSeq, 19);
    expect(msg.adminMeta?.kind, 'admin_triage_updated');
  });
}

