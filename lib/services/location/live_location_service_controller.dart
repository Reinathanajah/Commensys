import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import '../api_client.dart';
import '../app_error_logger.dart';
import '../auth_session_service.dart';
import '../location_service.dart';
import '../websocket_service.dart';
import 'live_location_ops.dart';
import 'live_location_state.dart';
import 'location_stream_coordinator.dart';
import 'presence_sync_helper.dart';
import 'user_presence_pin.dart';

class LiveLocationController extends ChangeNotifier {
  final LocationService locationService;
  final ApiClient api;
  final AuthSessionService authSession;
  final bool enablePositionStream;
  final LocationStreamCoordinator _coordinator = LocationStreamCoordinator();
  final LiveLocationState _state = LiveLocationState();
  StreamSubscription<Map<String, dynamic>>? _wsSub;

  LiveLocationController({required this.locationService, required this.api, required this.authSession, this.enablePositionStream = true});

  void attachSocket(CoordinationSocket? socket) {
    _wsSub?.cancel();
    if (socket == null) return;
    _wsSub = socket.messages.listen(_handlePresenceEvent);
  }

  void _handlePresenceEvent(Map<String, dynamic> event) {
    if (_state.disposed) return;
    final type = event['type'];
    if (type == 'presence.offline') {
      final uid = '${event['user_id'] ?? ''}';
      if (uid.isEmpty) return;
      _state.activeUsers = _state.activeUsers.where((u) => u.userId != uid).toList();
      _notifySafe();
    } else if (type == 'presence.updated') {
      final nested = event['presence'] ?? event['user'], raw = nested is Map<String, dynamic> ? nested : event;
      if (raw['latitude'] is num && raw['longitude'] is num && raw['user_id'] != null) {
        final pin = UserPresencePin.fromMap(raw);
        _state.activeUsers = [pin, ..._state.activeUsers.where((u) => u.userId != pin.userId)];
        _notifySafe();
      } else if (authSession.isAuthenticated) {
        unawaited(refreshActiveUsers());
      }
    }
  }

  LatLng? get currentPoint => _state.currentPoint;
  double? get accuracyM => _state.accuracyM;
  String get locationSource => _state.locationSource;
  String? get locationName => _state.locationName;
  String? get activeEventId => _state.activeIncidentId;
  Duration get pollInterval => _state.pollInterval;
  LocationAccess? get lastAccess => _state.lastAccess;
  List<UserPresencePin> get activeUsers => List.unmodifiable(_state.activeUsers);
  bool get hasLocation => _state.currentPoint != null;
  bool get hasUserMovedMap => _state.hasUserMovedMap;
  bool get isSyncingPresence => _state.isSyncingPresence;

  void markUserMovedMap() => _state.hasUserMovedMap = true;
  void recenterCameraFollow() { _state.hasUserMovedMap = false; _notifySafe(); }

  void bindActiveEvent(String? incidentId) {
    final clean = (incidentId ?? '').trim().isEmpty ? null : incidentId!.trim();
    if (_state.activeIncidentId == clean) return;
    _state.activeIncidentId = clean;
    final nextCadence = clean != null ? const Duration(seconds: 4) : const Duration(seconds: 12);
    _state.pollInterval = nextCadence;
    _coordinator.setSyncInterval(nextCadence, onPeriodicSync: _runPeriodicSync);
    if (clean != null && _state.currentPoint != null && !_state.disposed) {
      unawaited(syncPresenceNow(force: true));
    }
  }

  Future<LatLng?> acquireInitialPosition({bool requestPermission = false, bool forceGps = false}) async {
    final seq = ++_state.positionSeq;
    try {
      final snap = await resolveGpsSnapshot(locationService, requestPermission: requestPermission);
      _state.lastAccess = snap.access;
      if (snap.position == null || seq != _state.positionSeq || _state.disposed) {
        _notifySafe();
        return forceGps ? null : _state.currentPoint;
      }
      if (forceGps || _state.locationSource != 'manual' || _state.currentPoint == null) {
        if (_state.applyGps(snap.position!)) {
          _notifySafe();
        } else if (forceGps) {
          return null;
        }
      }
      await Future.wait([syncPresenceNow(force: true), refreshActiveUsers()]).timeout(const Duration(seconds: 2), onTimeout: () => const <dynamic>[]);
      _startCoordinator();
      return _state.currentPoint;
    } on MissingPluginException catch (err) {
      ignoreExpectedCleanup('LiveLocation', err); _notifySafe(); return forceGps ? null : _state.currentPoint;
    } on Exception catch (err) {
      recordHandledError('LiveLocation', err); _notifySafe(); return forceGps ? null : _state.currentPoint;
    }
  }

  Future<void> _runPeriodicSync() async {
    await syncPresenceNow(force: false);
    await refreshActiveUsers();
  }

  void _startCoordinator() {
    if (!enablePositionStream || _state.disposed) return;
    _coordinator.start(
      interval: _state.pollInterval,
      onPosition: (p) {
        if (_state.locationSource != 'manual') {
          ++_state.positionSeq;
          if (_state.applyGps(p)) _notifySafe();
          unawaited(syncPresenceNow());
        }
      },
      onPeriodicSync: _runPeriodicSync,
    );
  }

  Future<void> setManualPoint(LatLng point, {String? locationName, bool waitForSync = true}) async {
    if (!_state.applyManual(point, locationName: locationName)) return;
    _notifySafe();
    if (waitForSync) { await syncPresenceNow(force: false); } else { unawaited(syncPresenceNow(force: false)); }
    _startCoordinator();
  }

  Future<void> syncPresenceNow({bool force = false}) => executeSyncPresenceSnapshot(
    api: api, authSession: authSession, state: _state, force: force,
    onPollIntervalHint: (next) => _coordinator.setSyncInterval(next, onPeriodicSync: _runPeriodicSync),
  );

  Future<void> refreshActiveUsers() => executeRefreshActiveUsers(api: api, authSession: authSession, state: _state, notify: _notifySafe);

  void stopPolling() { _coordinator.stop(); _state.invalidateSequences(); }

  void _notifySafe() { if (!_state.disposed) notifyListeners(); }

  @override
  void dispose() { _state.disposed = true; _wsSub?.cancel(); stopPolling(); super.dispose(); }
}
