import 'dart:async';

import '../services/api_client.dart';
import '../services/app_config.dart';
import '../services/auth_session_service.dart';
import '../services/audio/incident_audio_player_service.dart';
import '../services/calls/call_signaling_controller.dart';
import '../services/live_location_controller.dart';
import '../services/location/device_identity_helper.dart';
import '../services/location/responder_tracker_controller.dart';
import '../services/location_service.dart';
import '../services/notifications/widget_notification_controller.dart';
import '../services/offline/offline_submission_queue.dart';
import '../services/relations/user_relations_controller.dart';
import '../services/reporter_coherence_controller.dart';
import '../services/websocket_service.dart';
import '../widgets/alerts/lapis_legit_stripes.dart';

class AppShellServices {
  final ApiClient api;
  final CoordinationSocket socket;
  final LocationService location;
  final AuthSessionService authSession;
  final LiveLocationController liveLocation;
  final OfflineSubmissionQueue offlineQueue;
  final IncidentAudioPlayerService audioPlayer;
  late final ReporterCoherenceController coherence;
  late final ResponderTrackerController responderTracker;
  late final UserRelationsController relations;
  late final WidgetNotificationController widgetNotifications;
  late final CallSignalingController calls;
  final bool _ownsApi, _ownsSocket, _ownsAuth, _ownsLiveLocation, _ownsOfflineQueue, _ownsAudioPlayer, _providedSocket;
  String _wsBoundToken = '', _wsBoundUrl = '';
  bool _disposed = false;

  AppShellServices._(this.api, this.socket, this.location, this.authSession, this.liveLocation, this.offlineQueue, this.audioPlayer, this._ownsApi, this._ownsSocket, this._providedSocket, this._ownsAuth, this._ownsLiveLocation, this._ownsOfflineQueue, this._ownsAudioPlayer) {
    coherence = ReporterCoherenceController(
      api: api, authSession: authSession, liveLocation: liveLocation,
      socket: socket, offlineQueue: offlineQueue,
    );
    responderTracker = ResponderTrackerController(api: api, authSession: authSession);
    relations = UserRelationsController(api: api, authSession: authSession, socket: socket);
    relations.onAuthorUnhidden = () {
      if (!_disposed) unawaited(coherence.hydrateInitialIncidents());
    };
    widgetNotifications = WidgetNotificationController(
      api: api, authSession: authSession, relations: relations,
    );
    coherence.onAccountDeleted = widgetNotifications.handleAccountDeletedFrame;
    calls = CallSignalingController(api: api, authSession: authSession);
    coherence.onPresenceUpdate = (frame) {
      final activeId = responderTracker.activeIncidentId;
      final eventId = frame['incident_id'] as String?;
      if (activeId != null && (eventId == null || eventId == activeId)) {
        responderTracker.pollNow();
      }
    };
    coherence.addListener(syncResponderTracking);
    liveLocation.attachSocket(socket);
  }

  factory AppShellServices({
    ApiClient? api, CoordinationSocket? socket, AuthSessionService? authSession, LocationService? location,
    LiveLocationController? liveLocation, IncidentAudioPlayerService? audioPlayer, OfflineSubmissionQueue? offlineQueue,
  }) {
    final resolvedApi = api ?? ApiClient();
    final resolvedSocket = socket ?? CoordinationSocket();
    final resolvedLoc = location ?? LocationService();
    final resolvedAuth = authSession ?? AuthSessionService(api: resolvedApi);
    final resolvedLive = liveLocation ?? LiveLocationController(
      locationService: resolvedLoc, api: resolvedApi, authSession: resolvedAuth,
    );
    return AppShellServices._(
      resolvedApi, resolvedSocket, resolvedLoc, resolvedAuth,
      resolvedLive, offlineQueue ?? OfflineSubmissionQueue(api: resolvedApi),
      audioPlayer ?? IncidentAudioPlayerService(),
      api == null, socket == null, socket != null, authSession == null,
      liveLocation == null, offlineQueue == null, audioPlayer == null,
    );
  }

  Future<void> bootstrap(bool Function() isMounted) async {
    await AppConfig.loadSavedBaseUrl();
    unawaited(DeviceIdentityHelper.warmPersistentIdentity());
    if (!isMounted()) return;
    if (authSession.isAuthenticated) {
      unawaited(liveLocation.acquireInitialPosition(requestPermission: false));
      final header = authSession.currentSession?.authorizationHeader ?? '';
      if (_ownsApi && header.isNotEmpty) {
        Future<void>.delayed(const Duration(milliseconds: 350), () {
          if (!_disposed && isMounted()) api.syncDeviceTimezone(authorizationHeader: header).catchError((_) => <String, dynamic>{});
        });
      }
    }
    await offlineQueue.initialize();
    if (_disposed || !isMounted()) return;
    if (!socket.isConnected && !_providedSocket) {
      _wsBoundToken = authSession.currentSession?.accessToken ?? '';
      _wsBoundUrl = AppConfig.wsUrlFor(AppConfig.baseUrl);
      socket.connect(url: _wsBoundUrl, authToken: _wsBoundToken.isEmpty ? null : _wsBoundToken);
    }
    if (!_providedSocket) {
      authSession.sessionListenable.addListener(_syncWsAuthBinding);
      AppConfig.baseUrlListenable.addListener(_syncWsAuthBinding);
    }
    widgetNotifications.attachRealtime(socket: socket);
    calls.attachRealtime(socket: socket, enablePolling: true);
    if (authSession.isAuthenticated) {
      Future<void>.delayed(const Duration(milliseconds: 250), () {
        if (!_disposed && isMounted() && authSession.isAuthenticated) unawaited(widgetNotifications.syncFromBackend(silent: true));
      });
    }
  }

  void _syncWsAuthBinding() {
    final nextToken = authSession.currentSession?.accessToken ?? '';
    final nextUrl = AppConfig.wsUrlFor(AppConfig.baseUrl);
    if ((nextToken == _wsBoundToken && nextUrl == _wsBoundUrl) || _providedSocket) return;
    _wsBoundToken = nextToken;
    _wsBoundUrl = nextUrl;
    socket.connect(url: nextUrl, authToken: nextToken.isEmpty ? null : nextToken, clearAuthToken: nextToken.isEmpty);
  }

  void syncResponderTracking() {
    final session = authSession.currentSession;
    if (session == null) { responderTracker.stop(); liveLocation.bindActiveEvent(null); return; }
    final taken = findActiveAcceptedIncident(coherence.recentIncidents, session.userId);
    final accepted = taken ?? coherence.recentIncidents.where((inc) => inc.status == 'accepted' && (session.role == 'admin' || inc.reporterRef == session.userId)).firstOrNull;
    if (accepted != null) { responderTracker.start(accepted.id); } else { responderTracker.stop(); }
    liveLocation.bindActiveEvent(taken?.id);
  }

  void dispose() {
    _disposed = true;
    if (!_providedSocket) {
      authSession.sessionListenable.removeListener(_syncWsAuthBinding);
      AppConfig.baseUrlListenable.removeListener(_syncWsAuthBinding);
    }
    coherence.removeListener(syncResponderTracking);
    calls.dispose(); widgetNotifications.dispose(); relations.dispose(); responderTracker.dispose(); coherence.dispose();
    if (_ownsOfflineQueue) offlineQueue.dispose();
    if (_ownsAudioPlayer) audioPlayer.dispose();
    if (_ownsLiveLocation) liveLocation.dispose();
    if (_ownsAuth) authSession.dispose();
    if (_ownsSocket) socket.dispose();
    if (_ownsApi) api.dispose();
  }
}
