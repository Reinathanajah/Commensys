import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/api_http_exception.dart';
import '../api_client.dart';
import '../app_error_logger.dart';
import '../auth_session_service.dart';
import 'live_location_state.dart';
import 'presence_sync_helper.dart';

Future<void> executeSyncPresenceSnapshot({
  required ApiClient api,
  required AuthSessionService authSession,
  required LiveLocationState state,
  required bool force,
  ValueChanged<Duration>? onPollIntervalHint,
}) async {
  if (state.isSyncingPresence || state.disposed) return;
  state.isSyncingPresence = true;
  try {
    final pointSnap = state.currentPoint;
    final incSnap = state.activeIncidentId;
    final out = await pushPooledPresenceSnapshot(
      api: api,
      session: authSession.currentSession,
      point: pointSnap,
      locationSource: state.locationSource,
      lastSyncedAt: state.lastSyncedAt,
      force: force,
      accuracyM: state.accuracyM,
      speedMps: state.speedMps,
      headingDeg: state.headingDeg,
      activeIncidentId: incSnap,
      lastSyncedPoint: state.lastSyncedPoint,
      lastSyncedIncidentId: state.lastSyncedIncidentId,
    );
    if (out.synced) {
      state.lastSyncedAt = DateTime.now();
      state.lastSyncedPoint = pointSnap;
      state.lastSyncedIncidentId = incSnap;
    }
    if (out.suggestedPollInterval != null) {
      state.pollInterval = out.suggestedPollInterval!;
      onPollIntervalHint?.call(state.pollInterval);
    }
  } on ApiHttpException catch (error) {
    recordHandledError('LiveLocation.sync', error);
  } on Exception catch (error) {
    recordHandledError('LiveLocation.sync', error);
  } finally {
    state.isSyncingPresence = false;
  }
}

Future<void> executeRefreshActiveUsers({
  required ApiClient api,
  required AuthSessionService authSession,
  required LiveLocationState state,
  required VoidCallback notify,
}) async {
  if (state.isRefreshingUsers || state.disposed) return;
  final session = authSession.currentSession;
  if (session == null || session.accessToken.isEmpty) {
    ++state.usersSeq;
    if (state.activeUsers.isNotEmpty) {
      state.activeUsers = const [];
      notify();
    }
    return;
  }
  final seq = ++state.usersSeq;
  state.isRefreshingUsers = true;
  try {
    final fetched = await fetchValidPresencePins(api: api, session: session);
    if (seq != state.usersSeq || state.disposed) return;
    state.activeUsers = fetched;
    notify();
  } on ApiHttpException catch (error) {
    recordHandledError('LiveLocation.users', error);
  } on Exception catch (error) {
    recordHandledError('LiveLocation.users', error);
  } finally {
    state.isRefreshingUsers = false;
  }
}
