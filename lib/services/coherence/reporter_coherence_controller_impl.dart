import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../../models/incident.dart';
import '../api_client.dart';
import '../auth_session_service.dart';
import '../live_location_controller.dart';
import '../media_capture_service.dart';
import '../offline/offline_submission_queue.dart';
import '../websocket_service.dart';
import 'coherence_bridge_factory.dart';
import 'in_app_event_banner_helper.dart';
import 'incident_dispatch_helper.dart';
import 'incident_report_helper.dart';
import 'pipeline_event_merger.dart';
import 'pipeline_refresh_helper.dart';
import 'ws_sync_bridge.dart';

class ReporterCoherenceController extends ChangeNotifier {
  final ApiClient api;
  final AuthSessionService authSession;
  final LiveLocationController liveLocation;
  final CoordinationSocket? socket;
  final OfflineSubmissionQueue? offlineQueue;

  final List<Incident> _recentIncidents = [];
  final Map<String, List<Map<String, dynamic>>> _pendingEvents = {};
  void Function(Map<String, dynamic> event)? onPresenceUpdate;
  void Function(Map<String, dynamic> event)? onAccountDeleted;
  void Function(InAppEventBannerPayload payload)? onTerminalBanner;
  WsSyncBridge? _syncBridge;
  Future<void>? _inFlightRefresh;
  String? lastHydrationError;
  bool _hydrated = false, _disposed = false;

  ReporterCoherenceController({
    required this.api, required this.authSession, required this.liveLocation,
    this.socket, this.offlineQueue, this.onPresenceUpdate,
  }) {
    if (socket != null) {
      _syncBridge = createCoherenceSyncBridge(
        socket: socket!, offlineQueue: offlineQueue, authSession: authSession,
        onEvent: applyPipelineEvent, onReconcileIncident: syncIncidentPipeline,
        onPresenceEvent: (f) { unawaited(liveLocation.refreshActiveUsers()); onPresenceUpdate?.call(f); },
        onAccountDeleted: _handleAccountDeleted,
        onReconnectOrResume: refreshActiveIncidents,
        recentIncidents: _recentIncidents, onRecordLocal: recordLocalIncident,
        hasActiveWork: () => !_hydrated || hasActiveBroadcast,
      );
    }
  }

  List<Incident> get recentIncidents => List.unmodifiable(_recentIncidents);

  Incident? get activeReporterBroadcast => findActiveReporterBroadcast(_recentIncidents, authSession.currentSession?.userId);

  bool get hasActiveBroadcast => activeReporterBroadcast != null;

  void _handleAccountDeleted(Map<String, dynamic> event) {
    if (_disposed) return;
    final activeUid = authSession.currentSession?.userId ?? '';
    final targetUid = (event['user_id'] ?? event['target_user_id'] ?? '').toString().trim();
    if (activeUid.isEmpty || targetUid.isEmpty || activeUid != targetUid) return;
    _recentIncidents.clear();
    _pendingEvents.clear();
    onAccountDeleted?.call(event);
    unawaited(authSession.clearInvalidatedSession());
    notifyListeners();
  }

  void purgeIncident(String incidentId) {
    _pendingEvents.remove(incidentId); final prev = _recentIncidents.length;
    _recentIncidents.removeWhere((item) => item.id == incidentId);
    if (_recentIncidents.length != prev && !_disposed) notifyListeners();
  }
  void recordLocalIncident(Incident incident) {
    final reconciled = replayBufferedPipelineEvents(incident, _pendingEvents);
    _recentIncidents..removeWhere((item) => item.id == reconciled.id)..insert(0, reconciled);
    if (!_disposed) notifyListeners();
  }
  void adoptServerIncidents(List<Incident> rows, {bool pruneMissing = false}) {
    if (rows.isEmpty && !pruneMissing) return;
    final seenIds = <String>{};
    for (final raw in rows) {
      final inc = replayBufferedPipelineEvents(raw, _pendingEvents);
      seenIds.add(inc.id);
      final idx = _recentIncidents.indexWhere((e) => e.id == inc.id);
      if (idx < 0) {
        _recentIncidents.add(inc);
      } else {
        _recentIncidents[idx] = mergePipelineEvent(_recentIncidents[idx], inc.toMap());
      }
    }
    if (pruneMissing) {
      _recentIncidents.removeWhere((e) => e.status != 'queued_offline' && !seenIds.contains(e.id));
    }
    _hydrated = true; lastHydrationError = null; if (!_disposed) notifyListeners();
  }
  void notifyTerminalOutcome({required String incidentId, required String eventTitle, required bool isCancelled, Incident? incidentSnapshot}) => onTerminalBanner?.call(InAppEventBannerPayload(incidentId: incidentId, eventTitle: eventTitle, isCancelled: isCancelled, incidentSnapshot: incidentSnapshot));
  Future<Incident> dispatchSos({
    required String idempotencyKey, String? category, String? description,
    CapturedPhoto? photo, String? photoUrl, String? voiceData, String? voiceMimeType,
    String? voiceUrl, String? voiceDuration, LatLng? fallbackPoint,
  }) async {
    assertNoActiveReporterBroadcast(_recentIncidents, authSession.currentSession?.userId, 'siaran');
    final incident = await sendCoherentSos(
      api: api, authSession: authSession, liveLocation: liveLocation, idempotencyKey: idempotencyKey, offlineQueue: offlineQueue,
      category: category, description: description, photo: photo, photoUrl: photoUrl, voiceData: voiceData, voiceMimeType: voiceMimeType, voiceUrl: voiceUrl, voiceDuration: voiceDuration, fallbackPoint: fallbackPoint,
    );
    recordLocalIncident(incident);
    return incident;
  }

  Future<Incident> submitIncidentReport({
    required String title, required String description, required String category,
    required String severity, CapturedPhoto? photo, String? photoUrl, String? videoUrl, List<Map<String, dynamic>>? mediaItems,
    String? voiceData, String? voiceMimeType, String? voiceUrl, String? voiceDuration, LatLng? overridePoint,
    String? overrideSource, double? overrideAccuracyM, String? locationName, String? locationToken,
    String? idempotencyKey, String channel = 'incident', bool quickSos = false,
  }) async {
    assertNoActiveReporterBroadcast(_recentIncidents, authSession.currentSession?.userId, 'laporan');
    final incident = await sendCoherentIncidentReport(
      api: api, authSession: authSession, liveLocation: liveLocation, offlineQueue: offlineQueue, idempotencyKey: idempotencyKey,
      title: title, description: description, category: category, severity: severity, photo: photo, photoUrl: photoUrl, videoUrl: videoUrl, mediaItems: mediaItems,
      voiceData: voiceData, voiceMimeType: voiceMimeType, voiceUrl: voiceUrl, voiceDuration: voiceDuration,
      overridePoint: overridePoint, overrideSource: overrideSource, overrideAccuracyM: overrideAccuracyM,
      locationName: locationName, locationToken: locationToken, channel: channel, quickSos: quickSos,
    );
    recordLocalIncident(incident);
    return incident;
  }

  Incident? applyPipelineEvent(Map<String, dynamic> rawEvent) {
    final event = normalizeIncidentWsFrame(rawEvent);
    if (event['type'] == 'incident.cluster_updated' && event['incident_ids'] is List) {
      final ids = (event['incident_ids'] as List).map((e) => e.toString().trim()).toSet();
      final nextCid = event['cluster_id']?.toString();
      var changed = false;
      for (var i = 0; i < _recentIncidents.length; i++) {
        if (!ids.contains(_recentIncidents[i].id)) continue;
        _recentIncidents[i] = _recentIncidents[i].copyWith(clusterId: nextCid, clearClusterId: nextCid == null);
        changed = true;
      }
      if (changed && !_disposed) notifyListeners();
      return null;
    }
    final targetId = (event['id'] ?? '').toString().trim();
    if (targetId.isEmpty) return null;
    final purged = event['type'] == 'incident.purged' || event['purged'] == true || event['purged_by_admin'] == true || event['purged_by_reporter'] == true;
    if (purged) { purgeIncident(targetId); return null; }
    final idx = _recentIncidents.indexWhere((item) => item.id == targetId);
    if (idx < 0) {
      (_pendingEvents[targetId] ??= []).add(Map<String, dynamic>.from(event));
      return null;
    }
    final updated = mergePipelineEvent(_recentIncidents[idx], event);
    _recentIncidents[idx] = updated;
    if (!_disposed) notifyListeners();
    return updated;
  }

  Future<Incident?> syncIncidentPipeline(String id) async {
    await reconcileSingleIncident(api: api, authSession: authSession, incidentId: id, isDisposed: () => _disposed, onApplyEvent: applyPipelineEvent);
    return _recentIncidents.where((item) => item.id == id).firstOrNull;
  }

  Future<bool> hydrateInitialIncidents({bool force = false}) async {
    if (_hydrated && !force) return true;
    final ok = await hydrateIncidentListFromServer(api: api, authSession: authSession, target: _recentIncidents, isDisposed: () => _disposed, onError: (e) { lastHydrationError = '$e'; if (!_disposed) notifyListeners(); }, onNotify: () { lastHydrationError = null; if (!_disposed) notifyListeners(); });
    if (ok) _hydrated = true;
    return ok;
  }

  Future<void> refreshActiveIncidents({bool forceFull = false}) {
    return _inFlightRefresh ??= hydrateAndSyncActive(
      api: api, authSession: authSession, target: _recentIncidents, hydrated: _hydrated && !forceFull,
      markHydrated: () => _hydrated = true, isDisposed: () => _disposed,
      onApplyEvent: applyPipelineEvent,
      onError: (e) { lastHydrationError = '$e'; if (!_disposed) notifyListeners(); },
      onNotify: () { lastHydrationError = null; if (!_disposed) notifyListeners(); },
    ).whenComplete(() => _inFlightRefresh = null);
  }

  @override
  void dispose() { _disposed = true; _syncBridge?.dispose(); super.dispose(); }
}
