import '../../models/incident.dart';
import '../auth_session_service.dart';
import '../offline/offline_submission_queue.dart';
import '../websocket_service.dart';
import 'ws_sync_bridge.dart';

bool _matchesOfflinePlaceholder(Incident candidate, Incident synced) {
  if (candidate.status != 'queued_offline') return false;
  if (synced.idempotencyKey != null &&
      candidate.id == 'offline-${synced.idempotencyKey}') {
    return true;
  }
  if (candidate.category == synced.category &&
      (candidate.latitude - synced.latitude).abs() < 1e-5 &&
      (candidate.longitude - synced.longitude).abs() < 1e-5) {
    return true;
  }
  return candidate.title == synced.title &&
      candidate.category == synced.category;
}

WsSyncBridge createCoherenceSyncBridge({
  required CoordinationSocket socket,
  required OfflineSubmissionQueue? offlineQueue,
  required AuthSessionService authSession,
  required Incident? Function(Map<String, dynamic> event) onEvent,
  Future<void> Function(String incidentId)? onReconcileIncident,
  void Function(Map<String, dynamic> event)? onPresenceEvent,
  void Function(Map<String, dynamic> event)? onAccountDeleted,
  required Future<void> Function() onReconnectOrResume,
  required List<Incident> recentIncidents,
  required void Function(Incident incident) onRecordLocal,
  bool Function()? hasActiveWork,
}) {
  return WsSyncBridge(
    socket: socket,
    offlineQueue: offlineQueue,
    onEvent: onEvent,
    onReconcileIncident: onReconcileIncident,
    onPresenceEvent: onPresenceEvent,
    onAccountDeleted: onAccountDeleted,
    onReconnectOrResume: onReconnectOrResume,
    readAuthHeader: () => authSession.currentSession?.authorizationHeader,
    hasActiveWork: hasActiveWork,
    onQueuedSynced: (synced) {
      recentIncidents.removeWhere((i) => _matchesOfflinePlaceholder(i, synced));
      onRecordLocal(synced);
    },
  )..start();
}
