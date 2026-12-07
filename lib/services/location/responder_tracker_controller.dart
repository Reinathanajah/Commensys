import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../api/api_http_exception.dart';
import '../api_client.dart';
import '../app_error_logger.dart';
import '../auth_session_service.dart';
import '../notifications/home_widget_platform_bridge.dart';
import '../osrm/osrm_route_service.dart';

/// Polls responder live telemetry for the active incident on Reporter/Caller screens.
class ResponderTrackerController extends ChangeNotifier {
  final OsrmRouteService routeService;
  final Duration pollInterval;

  Timer? _timer;
  bool _disposed = false;
  bool _inFlight = false;
  String? _incidentId;
  final Set<String> _notifiedEnrouteKeys = <String>{};
  final Set<String> _notifiedArrivedKeys = <String>{};
  ResponderLocationSnapshot? snapshot;
  String? error;

  ResponderTrackerController({
    ApiClient? api,
    OsrmRouteService? routeService,
    AuthSessionService? authSession,
    this.pollInterval = const Duration(seconds: 5),
  }) : routeService = routeService ?? OsrmRouteService(api: api, authSession: authSession);

  String? get activeIncidentId => _incidentId;
  bool get isTracking => _timer != null && !_disposed;
  LatLng? get responderPosition => snapshot?.position;
  List<LatLng> get routePoints => snapshot?.points ?? const [];
  List<ResponderEntry> get responders => snapshot?.responders ?? const [];
  List<ResponderEntry> get activeResponders =>
      responders.where((r) => r.position != null).toList();
  List<List<LatLng>> get additionalResponderRoutes =>
      responders.skip(1).map((r) => r.points).where((pts) => pts.length >= 2).toList();
  bool get arrived => snapshot?.arrived == true;

  void start(String incidentId) {
    if (_incidentId == incidentId && isTracking) return;
    stop();
    _incidentId = incidentId;
    unawaited(pollNow());
  }

  Future<void> pollNow() async {
    if (_disposed || _inFlight || _incidentId == null) return;
    final auth = routeService.authSession?.currentSession?.authorizationHeader;
    if (auth == null || auth.isEmpty) return;

    _inFlight = true;
    try {
      final snap = await routeService.fetchResponderLocation(incidentId: _incidentId!);
      if (_disposed) return;
      snapshot = snap;
      error = null;
      _emitResponderOsNotifications(_incidentId!, snap);
      if (snap.arrived) {
        stop();
      } else {
        _scheduleNext();
      }
    } on ApiHttpException catch (e) {
      recordHandledError('ResponderTracker', e);
      error = extractReadableApiError(e);
      _scheduleNext();
    } on Exception catch (e) {
      recordHandledError('ResponderTracker', e);
      error = extractReadableApiError(e);
      _scheduleNext();
    } finally {
      _inFlight = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _emitResponderOsNotifications(String incidentId, ResponderLocationSnapshot snap) {
    if (!snap.assigned) return;
    final list = snap.responders;
    if (list.isEmpty) {
      final name = (snap.responderName ?? 'Relawan').trim();
      final key = '$incidentId:$name';
      if (snap.arrived) {
        if (_notifiedArrivedKeys.add(key)) {
          unawaited(HomeWidgetPlatformBridge.showResponderStatusNotification(title: 'Relawan Tiba', body: '$name sudah tiba di lokasi'));
        }
      } else if (snap.online) {
        if (_notifiedEnrouteKeys.add(key)) {
          unawaited(HomeWidgetPlatformBridge.showResponderStatusNotification(title: 'Relawan Menuju Lokasi', body: '$name menuju lokasi'));
        }
      }
      return;
    }
    for (final r in list) {
      final name = (r.responderName ?? 'Relawan').trim();
      final key = '$incidentId:${r.responderId}';
      if (r.arrived) {
        if (_notifiedArrivedKeys.add(key)) {
          unawaited(HomeWidgetPlatformBridge.showResponderStatusNotification(title: 'Relawan Tiba', body: '$name sudah tiba di lokasi'));
        }
      } else if (r.online) {
        if (_notifiedEnrouteKeys.add(key)) {
          unawaited(HomeWidgetPlatformBridge.showResponderStatusNotification(title: 'Relawan Menuju Lokasi', body: '$name menuju lokasi'));
        }
      }
    }
  }

  void _scheduleNext() {
    _timer?.cancel();
    if (_disposed || _incidentId == null || arrived) return;
    _timer = Timer(pollInterval, () => unawaited(pollNow()));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}
