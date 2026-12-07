import 'package:flutter/foundation.dart';

import '../../models/incident.dart';
import '../api/api_http_exception.dart';
import '../api_client.dart';
import '../app_error_logger.dart';
import '../auth_session_service.dart';
import 'pipeline_event_merger.dart';

Future<void> reconcileSingleIncident({
  required ApiClient api, required AuthSessionService authSession, required String incidentId,
  required bool Function() isDisposed, required void Function(Map<String, dynamic> event) onApplyEvent,
}) async {
  if (isDisposed()) return;
  final auth = authSession.currentSession?.authorizationHeader ?? '';
  try {
    final full = await api.fetchIncident(ticketId: incidentId, authorizationHeader: auth);
    if (!isDisposed() && (full['id'] ?? '').toString().isNotEmpty) { onApplyEvent(full); return; }
  } on ApiHttpException catch (err) {
    recordHandledError('PipelineSync.full', err);
  } on Exception catch (err) {
    recordHandledError('PipelineSync.full', err);
  }
  if (isDisposed()) return;
  try {
    final summary = await api.fetchIncidentPipeline(incidentId: incidentId, authorizationHeader: auth.isEmpty ? null : auth);
    if (!isDisposed()) {
      onApplyEvent({
        'id': incidentId, 'status': summary['current_status'], 'accepted_by': summary['accepted_by'],
        'offered_to': summary['offered_to'], 'offered_volunteers': summary['offered_volunteers'],
        'accepted_volunteers': summary['accepted_volunteers'], 'stage_timestamps': summary['stage_timestamps'], 'stages': summary['stages'],
      });
    }
  } on ApiHttpException catch (err) {
    recordHandledError('PipelineSync.summary', err);
  } on Exception catch (err) {
    recordHandledError('PipelineSync.summary', err);
  }
}

/// Queries active backend ticket snapshots + pipeline telemetry for local reconciliation.
Future<void> syncActiveIncidentsPipeline({
  required ApiClient api,
  required AuthSessionService authSession,
  required List<Incident> incidents,
  required bool Function() isDisposed,
  required void Function(Map<String, dynamic> event) onApplyEvent,
}) async {
  final activeIds = incidents
      .where((i) => i.status != 'resolved' && i.status != 'cancelled' && i.status != 'queued_offline')
      .map((i) => i.id)
      .toList();
  for (final id in activeIds) {
    if (isDisposed()) break;
    await reconcileSingleIncident(
      api: api,
      authSession: authSession,
      incidentId: id,
      isDisposed: isDisposed,
      onApplyEvent: onApplyEvent,
    );
  }
}

Future<bool> hydrateInitialIncidentsFromServer({
  required ApiClient api,
  required AuthSessionService authSession,
  required bool Function() isDisposed,
  required void Function(Incident incident) onRecordIfMissingOrFresher,
  void Function(Object error)? onError,
}) async {
  final auth = authSession.currentSession?.authorizationHeader ?? '';
  if (auth.isEmpty || isDisposed()) return false;
  try {
    final raw = await api.fetchIncidents(authorizationHeader: auth);
    if (isDisposed()) return false;
    for (var i = 0; i < raw.length; i += 30) {
      if (i > 0) await Future<void>.delayed(Duration.zero);
      if (isDisposed()) return false;
      final end = (i + 30) < raw.length ? (i + 30) : raw.length;
      for (var j = i; j < end; j++) {
        onRecordIfMissingOrFresher(Incident.fromMap(raw[j]));
      }
    }
    return true;
  } on ApiHttpException catch (err) {
    recordHandledError('PipelineSync.init', err);
    if (!isDisposed()) onError?.call(err);
    return false;
  } on Exception catch (err) {
    recordHandledError('PipelineSync.init', err);
    if (!isDisposed()) onError?.call(err);
    return false;
  }
}

Future<bool> hydrateIncidentListFromServer({
  required ApiClient api,
  required AuthSessionService authSession,
  required List<Incident> target,
  required bool Function() isDisposed,
  required VoidCallback onNotify,
  void Function(Object error)? onError,
}) async {
  final serverIds = <String>{};
  final ok = await hydrateInitialIncidentsFromServer(
    api: api,
    authSession: authSession,
    isDisposed: isDisposed,
    onRecordIfMissingOrFresher: (inc) {
      serverIds.add(inc.id);
      final idx = target.indexWhere((e) => e.id == inc.id);
      if (idx < 0) {
        target.add(inc);
      } else {
        target[idx] = mergePipelineEvent(target[idx], inc.toMap());
      }
    },
    onError: onError,
  );
  if (!ok || isDisposed()) return false;
  target.removeWhere((e) => e.status != 'queued_offline' && !serverIds.contains(e.id));
  onNotify();
  return true;
}

Future<void> hydrateAndSyncActive({
  required ApiClient api, required AuthSessionService authSession, required List<Incident> target,
  required bool hydrated, required VoidCallback markHydrated, required bool Function() isDisposed,
  required void Function(Map<String, dynamic> event) onApplyEvent, required VoidCallback onNotify, void Function(Object error)? onError,
}) async {
  final activeCount = target.where((i) => i.status != 'resolved' && i.status != 'cancelled' && i.status != 'queued_offline').length;
  if (!hydrated || activeCount > 5) {
    final ok = await hydrateIncidentListFromServer(api: api, authSession: authSession, target: target, isDisposed: isDisposed, onNotify: onNotify, onError: onError);
    if (ok) markHydrated();
    return;
  }
  await syncActiveIncidentsPipeline(api: api, authSession: authSession, incidents: target, isDisposed: isDisposed, onApplyEvent: onApplyEvent);
}
