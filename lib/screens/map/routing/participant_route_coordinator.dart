import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../../models/incident.dart';
import '../../../services/api_client.dart';
import '../../../services/live_location_controller.dart';
import '../../../services/osrm/route_prefetch_cache.dart';
import '../../../widgets/map/osm_avatar_pin.dart';
import '../../../widgets/map/participant_marker_pin.dart';
import 'participant_route_preview_helper.dart';
import 'participant_snake_animator.dart';

bool _hasOverlayDelta(List<ParticipantMapOverlay> prev, List<ParticipantMapOverlay> next) {
  if (prev.length != next.length) return true;
  for (var i = 0; i < prev.length; i++) {
    final a = prev[i], b = next[i];
    if (a.userId != b.userId) return true;
    if ((a.position.latitude - b.position.latitude).abs() > 1e-5 ||
        (a.position.longitude - b.position.longitude).abs() > 1e-5) {
      return true;
    }
  }
  return false;
}

/// Coordinates participant coordinate loading, realtime moving snake polling, and focus camera fitting.
class ParticipantRouteCoordinator extends ChangeNotifier {
  static const Duration kLivePollInterval = Duration(seconds: 5);

  final RoutePrefetchCache cache;
  final ParticipantRoutesAnimator animator;

  String? _syncKey, _loadedIncidentId;
  int _seq = 0;
  Timer? _pollTimer;
  bool _pollInFlight = false;
  DateTime? _lastImmediateRefreshAt;
  List<UserPresencePin> _latestLivePins = const <UserPresencePin>[];
  List<ParticipantMapOverlay> _overlays = const <ParticipantMapOverlay>[];

  ParticipantRouteCoordinator({required TickerProvider vsync, required this.cache})
      : animator = ParticipantRoutesAnimator(vsync: vsync);

  List<ParticipantMapOverlay> get overlays => _overlays;
  String? get loadedIncidentId => _loadedIncidentId;

  List<MapParticipantPinData> get markerPins => [
        for (final p in _overlays)
          (point: p.position, userId: p.userId, displayName: p.displayName, color: p.spectrumColor, avatar: p.avatar),
      ];

  List<({List<LatLng> points, Color color, bool isEstimateOnly})> visibleRoutes({required bool reducedMotion}) =>
      animator.visiblePolylines(reducedMotion: reducedMotion);

  List<LatLng> allBoundPoints() => [for (final p in _overlays) ...[p.position, ...p.routePoints]];

  void invalidateForIncidentSwitch() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _syncKey = null;
    _seq++;
    _overlays = const <ParticipantMapOverlay>[];
    _loadedIncidentId = null;
    animator.clear();
  }

  bool _hasLivePinMovementForOverlays(List<UserPresencePin> livePins) {
    if (_overlays.isEmpty || livePins.isEmpty) return false;
    final byId = <String, LatLng>{for (final p in livePins) p.userId: p.point};
    for (final ov in _overlays) {
      final next = byId[ov.userId];
      if (next == null) continue;
      if ((next.latitude - ov.position.latitude).abs() > 5e-5 ||
          (next.longitude - ov.position.longitude).abs() > 5e-5) {
        return true;
      }
    }
    return false;
  }

  void _triggerPollOnce({
    required Incident incident, required ApiClient? api, required String authHeader,
    required Map<String, MapAvatarInfo> directoryAvatars, required String? skipSelfUserId,
    required bool Function() isMounted, required int seq,
  }) {
    if (!isMounted() || seq != _seq || _pollInFlight || api == null) return;
    _pollInFlight = true;
    unawaited(loadParticipantMapOverlays(
      incident: incident, routeCache: cache, api: api, authHeader: authHeader,
      directoryAvatars: directoryAvatars, livePins: _latestLivePins, skipSelfUserId: skipSelfUserId,
    ).then((loaded) {
      if (!isMounted() || seq != _seq || loaded.isEmpty) return;
      if (_hasOverlayDelta(_overlays, loaded)) {
        _overlays = loaded;
        animator.updateOverlaysLive(loaded);
        notifyListeners();
      }
    }).whenComplete(() => _pollInFlight = false));
  }

  void _startLivePolling({
    required Incident incident, required ApiClient? api, required String authHeader,
    required Map<String, MapAvatarInfo> directoryAvatars,
    required String? skipSelfUserId, required bool Function() isMounted, required int seq,
  }) {
    _pollTimer?.cancel();
    if (api == null || const {'resolved', 'cancelled', 'closed'}.contains(incident.status)) return;
    _pollTimer = Timer.periodic(kLivePollInterval, (_) {
      if (!isMounted() || seq != _seq) { _pollTimer?.cancel(); return; }
      _triggerPollOnce(
        incident: incident, api: api, authHeader: authHeader,
        directoryAvatars: directoryAvatars, skipSelfUserId: skipSelfUserId,
        isMounted: isMounted, seq: seq,
      );
    });
  }

  void sync({
    required Incident? incident, required ApiClient? api, required String authHeader,
    required Map<String, MapAvatarInfo> directoryAvatars, required List<UserPresencePin> livePins,
    required String? skipSelfUserId, required int refreshEpoch, required bool reducedMotion,
    required bool Function() isMounted, required void Function(Incident incident, List<ParticipantMapOverlay> loaded) onLoaded,
    bool livePollingEnabled = true,
  }) {
    _latestLivePins = livePins;
    if (incident == null) {
      if (_overlays.isNotEmpty || _loadedIncidentId != null || _syncKey != null) invalidateForIncidentSwitch();
      return;
    }
    if (!livePollingEnabled) {
      _pollTimer?.cancel();
      _pollTimer = null;
      _syncKey = '${incident.id}::paused';
      return;
    }
    final nextKey = '${incident.id}::${incident.acceptedVolunteers.length}::${skipSelfUserId ?? ''}::${authHeader.isNotEmpty}::$refreshEpoch::$livePollingEnabled';
    if (nextKey == _syncKey) {
      final now = DateTime.now();
      final due = _lastImmediateRefreshAt == null || now.difference(_lastImmediateRefreshAt!) >= const Duration(seconds: 2);
      if (due && _hasLivePinMovementForOverlays(livePins)) {
        _lastImmediateRefreshAt = now;
        final currentSeq = _seq;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _triggerPollOnce(
            incident: incident, api: api, authHeader: authHeader,
            directoryAvatars: directoryAvatars, skipSelfUserId: skipSelfUserId,
            isMounted: isMounted, seq: currentSeq,
          );
        });
      }
      return;
    }
    _syncKey = nextKey;
    final seq = ++_seq;
    if (_loadedIncidentId != null && _loadedIncidentId != incident.id) {
      _overlays = const <ParticipantMapOverlay>[];
      _loadedIncidentId = null;
      animator.clear();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!isMounted() || seq != _seq) return;
      unawaited(loadParticipantMapOverlays(
        incident: incident, routeCache: cache, api: api, authHeader: authHeader,
        directoryAvatars: directoryAvatars, livePins: _latestLivePins, skipSelfUserId: skipSelfUserId,
      ).then((loaded) {
        if (!isMounted() || seq != _seq) return;
        _loadedIncidentId = incident.id;
        _overlays = loaded;
        animator.animateOverlays(loaded, reducedMotion: reducedMotion);
        onLoaded(incident, loaded);
        notifyListeners();
        _startLivePolling(
          incident: incident, api: api, authHeader: authHeader, directoryAvatars: directoryAvatars,
          skipSelfUserId: skipSelfUserId, isMounted: isMounted, seq: seq,
        );
      }));
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    animator.dispose();
    super.dispose();
  }
}
