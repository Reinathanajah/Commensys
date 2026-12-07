import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import '../../models/incident.dart';
import '../../services/api_client.dart';
import '../../services/auth_session_service.dart';
import '../../services/live_location_controller.dart';
import '../../services/location/responder_tracker_controller.dart';
import '../../services/location_service.dart';
import '../../services/osrm/route_models.dart';
import '../../services/osrm/route_prefetch_cache.dart';
import '../../services/relations/user_relations_controller.dart';
import '../../services/reporter_coherence_controller.dart';
import '../../widgets/map/animated_route_polyline.dart';
import '../../widgets/map/osm_avatar_pin.dart';
import '../../widgets/map/osm_map.dart';
import 'filter/map_location_filter_controller.dart';
import 'filter/map_location_filter_state.dart';
import 'map_camera_and_avatars.dart';
import 'map_route_estimator.dart';
import 'routing/map_body_viewport_builder.dart';
import 'routing/map_route_resolution.dart';
import 'routing/participant_route_coordinator.dart';

class MapScreenBody extends StatefulWidget {
  final LocationAccess? access; final Position? position; final String? error; final bool loading, tileFailed;
  final MapController mapController; final LiveLocationController? liveLocation; final ReporterCoherenceController? coherence;
  final ResponderTrackerController? responderTracker; final ApiClient? api; final AuthSessionService? authSession;
  final UserRelationsController? relations; final List<Incident> fallbackIncidents; final Map<String, MapAvatarInfo> directoryAvatars;
  final String currentLocationAddress; final int refreshEpoch; final ValueChanged<Incident> onOpenIncidentDetail;
  final VoidCallback onOpenSettings, onActivateLocation, onTileError;
  final VoidCallback? onOpenLocationFilter;
  final MapLocationFilterController? locationFilter;
  const MapScreenBody({super.key, required this.access, required this.position, required this.error, required this.loading, required this.tileFailed, required this.mapController, this.liveLocation, this.coherence, this.responderTracker, this.api, this.authSession, this.relations, this.fallbackIncidents = const <Incident>[], this.directoryAvatars = const {}, this.currentLocationAddress = '', this.refreshEpoch = 0, required this.onOpenIncidentDetail, required this.onOpenSettings, required this.onActivateLocation, required this.onTileError, this.onOpenLocationFilter, this.locationFilter});
  @override
  State<MapScreenBody> createState() => _MapScreenBodyState();
}

class _MapScreenBodyState extends State<MapScreenBody> with TickerProviderStateMixin {
  final RoutePrefetchCache _routeCache = RoutePrefetchCache();
  late final MapRoutePreviewAnimator _routeAnim = MapRoutePreviewAnimator(vsync: this);
  late final ParticipantRouteCoordinator _partCoord = ParticipantRouteCoordinator(vsync: this, cache: _routeCache);
  String? _selectedIncidentId, _lastHydratedKey, _syncedBoundEventId, _selectedTravelMode, _modeInitializedId;
  LatLng? _lastRouteOrigin; DateTime? _lastRouteAt; RouteResult? _ticketRoute;
  int _selectedRouteIdx = 0, _routeReqSeq = 0; bool _hasUserSelectedRoute = false, _hideRouteByUntap = false;
  @override
  void dispose() { _partCoord.dispose(); _routeAnim.dispose(); super.dispose(); }
  bool get _reducedMotion => MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  void _fitRouteBounds(RouteResult? route, LatLng origin, Incident inc, {bool includeOrigin = true}) => fitMapCameraToRoute(controller: widget.mapController, routePoints: route?.selectedRoute(_selectedRouteIdx)?.points ?? const <LatLng>[], origin: includeOrigin ? origin : null, destination: LatLng(inc.latitude, inc.longitude), extraPoints: _partCoord.loadedIncidentId == inc.id ? _partCoord.allBoundPoints() : const <LatLng>[]);

  void _applyResolvedRoute(Incident inc, LatLng origin, RouteResult hit, {required bool fitBounds}) {
    if (!mounted || _hideRouteByUntap || (_selectedIncidentId ?? inc.id) != inc.id || _selectedTravelMode != hit.profile) return;
    final pts = hit.selectedRoute(_selectedRouteIdx)?.points ?? const <LatLng>[];
    setState(() => _ticketRoute = hit);
    if (pts.length >= 2) _routeAnim.showRoute(pts, reducedMotion: _reducedMotion, animateFromStart: false);
    if (fitBounds && _hasUserSelectedRoute) _fitRouteBounds(hit, origin, inc);
  }

  void _prefetchRoutes(LatLng origin, Incident inc, String? activeMode, int seq, {bool fitBounds = true}) {
    final api = widget.api;
    if (api == null) return;
    final auth = widget.authSession?.currentSession?.authorizationHeader;
    if (activeMode != null) {
      unawaited(_routeCache.fetchSingleMode(api: api, authHeader: auth, origin: origin, incident: inc, mode: activeMode).then((h) { if (h != null) _applyResolvedRoute(inc, origin, h, fitBounds: fitBounds); }));
    }
    unawaited(_routeCache.prefetchAllModes(api: api, authHeader: auth, origin: origin, incident: inc).then((byMode) {
      final m = _selectedTravelMode ?? activeMode, hit = m == null ? null : (byMode[m] ?? _routeCache.getCached(inc.id, origin, m));
      if (hit != null) _applyResolvedRoute(inc, origin, hit, fitBounds: false);
    }));
  }

  void _selectAndRouteToIncident(Incident inc, LatLng origin, {required String profile, bool animateFromStart = true}) {
    final mode = normalizeMapTravelMode(profile), seq = ++_routeReqSeq;
    _modeInitializedId = inc.id; _hasUserSelectedRoute = true; _hideRouteByUntap = false;
    _lastRouteOrigin = origin; _lastRouteAt = DateTime.now(); _lastHydratedKey = '${inc.id}::$mode';
    final cached = _routeCache.getCached(inc.id, origin, mode), nextRoute = cached ?? buildInstantRouteEstimate(origin: origin, incident: inc, profile: mode);
    final pts = nextRoute.selectedRoute(0)?.points ?? const <LatLng>[];
    setState(() { _selectedIncidentId = inc.id; _selectedTravelMode = mode; _ticketRoute = nextRoute; _selectedRouteIdx = 0; });
    if (pts.length >= 2) _routeAnim.showRoute(pts, reducedMotion: _reducedMotion, animateFromStart: animateFromStart);
    _fitRouteBounds(nextRoute, origin, inc);
    if (cached == null) _prefetchRoutes(origin, inc, mode, seq);
  }

  void _focusIncidentOnBrowse(Incident inc, LatLng origin, String? uid) {
    _partCoord.invalidateForIncidentSwitch();
    if (isUserRegisteredOnIncident(inc, uid)) { _selectAndRouteToIncident(inc, origin, profile: _selectedTravelMode ?? kMapTravelModeWalk); return; }
    _routeReqSeq++; _modeInitializedId = inc.id; _hasUserSelectedRoute = false; _hideRouteByUntap = false; _lastHydratedKey = null;
    _routeAnim.resetImmediate();
    setState(() { _selectedIncidentId = inc.id; _selectedTravelMode = null; _ticketRoute = null; _selectedRouteIdx = 0; });
    focusMapCameraOnPoint(widget.mapController, LatLng(inc.latitude, inc.longitude));
  }

  void _applyCachedInitialRoute(RouteResult cached, Incident selectedInc, LatLng origin, int seq, bool isLiveOriginRefresh, bool shouldFit) {
    final pts = cached.selectedRoute(_selectedRouteIdx)?.points ?? const <LatLng>[];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || seq != _routeReqSeq) return;
      setState(() => _ticketRoute = cached);
      if (pts.length >= 2) _routeAnim.showRoute(pts, reducedMotion: _reducedMotion, animateFromStart: !_hasUserSelectedRoute && !isLiveOriginRefresh);
      if (shouldFit && _hasUserSelectedRoute) _fitRouteBounds(cached, origin, selectedInc);
    });
  }

  void _ensureInitialRouteHydrated(Incident? selectedInc, LatLng origin, String? activeMode) {
    if (selectedInc == null) return;
    final key = '${selectedInc.id}::${activeMode ?? 'prefetch'}';
    final isLiveOriginRefresh = _lastHydratedKey == key && _ticketRoute != null && !_ticketRoute!.estimateOnly;
    final movedM = _lastRouteOrigin == null ? 0.0 : const Distance().as(LengthUnit.Meter, _lastRouteOrigin!, origin);
    final shouldFit = !isLiveOriginRefresh || movedM >= 500.0;
    if (!shouldHydrateTicketRoute(key: key, lastKey: _lastHydratedKey, origin: origin, lastOrigin: _lastRouteOrigin, lastFetchedAt: _lastRouteAt)) return;
    final seq = ++_routeReqSeq;
    _lastHydratedKey = key; _lastRouteOrigin = origin; _lastRouteAt = DateTime.now();
    if (activeMode == null) { _prefetchRoutes(origin, selectedInc, null, seq, fitBounds: false); return; }
    final cached = _routeCache.getCached(selectedInc.id, origin, activeMode);
    if (cached != null) {
      _applyCachedInitialRoute(cached, selectedInc, origin, seq, isLiveOriginRefresh, shouldFit);
      return;
    }
    if (!isLiveOriginRefresh) {
      final instant = buildInstantRouteEstimate(origin: origin, incident: selectedInc, profile: activeMode), pts = instant.selectedRoute(_selectedRouteIdx)?.points ?? const <LatLng>[];
      WidgetsBinding.instance.addPostFrameCallback((_) { if (!mounted || seq != _routeReqSeq) return; if (pts.length >= 2) _routeAnim.showRoute(pts, reducedMotion: _reducedMotion, animateFromStart: false); if (_hasUserSelectedRoute) _fitRouteBounds(instant, origin, selectedInc); });
    }
    _prefetchRoutes(origin, selectedInc, activeMode, seq, fitBounds: shouldFit);
  }
  void _onSelectTravelMode(String mode, Incident? selectedInc, LatLng origin, List<LatLng> activePts, String? currentActiveMode) {
    final normalized = normalizeMapTravelMode(mode);
    if (currentActiveMode != null && normalizeMapTravelMode(currentActiveMode) == normalized) {
      _routeReqSeq++; _hasUserSelectedRoute = false; _hideRouteByUntap = true;
      setState(() { _selectedTravelMode = null; _ticketRoute = null; _selectedRouteIdx = 0; });
      _routeAnim.retractRoute(activePts, reducedMotion: _reducedMotion, onCleared: () { if (mounted) setState(() {}); });
    } else if (selectedInc != null) { _selectAndRouteToIncident(selectedInc, origin, profile: normalized, animateFromStart: true); }
    else { setState(() { _selectedTravelMode = normalized; _hideRouteByUntap = false; }); }
  }
  void _syncBoundLiveEvent(Incident? lockedInc) {
    if (_syncedBoundEventId == lockedInc?.id || widget.liveLocation == null) return;
    _syncedBoundEventId = lockedInc?.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.liveLocation?.bindActiveEvent(_syncedBoundEventId);
    });
  }

  String? _resolveAndInitActiveMode(Incident? selectedInc, String? uid) {
    if (selectedInc == null || _modeInitializedId == selectedInc.id) return _selectedTravelMode;
    final activeMode = shouldAutoArmWalkForIncident(selectedInc, uid) ? kMapTravelModeWalk : null;
    final initId = selectedInc.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _modeInitializedId != initId) {
        setState(() {
          _modeInitializedId = initId;
          _selectedTravelMode = activeMode;
          _hideRouteByUntap = false;
        });
      }
    });
    return activeMode;
  }

  void _syncParticipantCoordinator({
    required Incident? selectedInc,
    required List<UserPresencePin> userPins,
    required String? uid,
    required String? activeMode,
    required LatLng origin,
    required bool isTabVisible,
  }) {
    final skipSelf = (uid != null && activeMode != null && !_hideRouteByUntap) ? uid : null;
    _partCoord.sync(
      incident: selectedInc,
      api: widget.api,
      authHeader: widget.authSession?.currentSession?.authorizationHeader ?? '',
      directoryAvatars: widget.directoryAvatars,
      livePins: userPins,
      skipSelfUserId: skipSelf,
      refreshEpoch: widget.refreshEpoch,
      reducedMotion: _reducedMotion,
      isMounted: () => mounted,
      livePollingEnabled: isTabVisible,
      onLoaded: (inc, loaded) {
        final isFocused = _selectedIncidentId == inc.id || (_selectedIncidentId == null && selectedInc?.id == inc.id);
        if (loaded.isNotEmpty && isFocused) {
          _fitRouteBounds(_ticketRoute, origin, inc, includeOrigin: activeMode != null && !_hideRouteByUntap);
        }
      },
    );
  }

  Widget _buildMapContent(BuildContext context, LatLng? localPoint) {
    final point = widget.liveLocation?.currentPoint ?? localPoint;
    final origin = point ?? initialMapCenter;
    final uid = widget.authSession?.currentSession?.userId;
    final filterState = widget.locationFilter?.state;
    final hasFilter = filterState != null && filterState.hasActiveFilter;
    final filteredCoherence = hasFilter && widget.coherence?.recentIncidents != null
        ? filterIncidentsByLocationState(widget.coherence!.recentIncidents, filterState)
        : widget.coherence?.recentIncidents;
    final filteredFallback = hasFilter
        ? filterIncidentsByLocationState(widget.fallbackIncidents, filterState)
        : widget.fallbackIncidents;
    final ent = resolveMapEntities(
      liveLocation: widget.liveLocation,
      localPoint: localPoint,
      coherenceIncidents: filteredCoherence,
      fallbackIncidents: filteredFallback,
      relations: widget.relations,
      userId: uid,
      selectedIncidentId: _selectedIncidentId,
    );
    _syncBoundLiveEvent(ent.lockedInc);
    final selectedInc = ent.selectedInc;
    final activeMode = _resolveAndInitActiveMode(selectedInc, uid);
    final isTabVisible = TickerMode.valuesOf(context).enabled;
    if (isTabVisible) _ensureInitialRouteHydrated(selectedInc, origin, activeMode);
    final rs = resolveMapRouteViewState(
      selectedInc: selectedInc,
      activeMode: activeMode,
      origin: origin,
      routeCache: _routeCache,
      ticketRoute: _ticketRoute,
      selectedRouteIdx: _selectedRouteIdx,
      trackerPoints: widget.responderTracker?.routePoints ?? const <LatLng>[],
      additionalResponderRoutes: widget.responderTracker?.additionalResponderRoutes ?? const <List<LatLng>>[],
      hasUserSelectedRoute: _hasUserSelectedRoute,
      hideRouteByUntap: _hideRouteByUntap,
    );
    _syncParticipantCoordinator(
      selectedInc: selectedInc,
      userPins: ent.userPins,
      uid: uid,
      activeMode: activeMode,
      origin: origin,
      isTabVisible: isTabVisible,
    );
    return buildMapBodyViewport(
      context: context, access: widget.access, position: widget.position, error: widget.error, loading: widget.loading,
      tileFailed: widget.tileFailed, mapController: widget.mapController, liveLocation: widget.liveLocation,
      responderTracker: widget.responderTracker, authSession: widget.authSession, userPins: ent.userPins,
      rawIncidents: ent.rawIncidents, activeTickets: ent.activeTickets, lockedInc: ent.lockedInc, selectedInc: selectedInc,
      directoryAvatars: widget.directoryAvatars, currentLocationAddress: widget.currentLocationAddress,
      refreshEpoch: widget.refreshEpoch, origin: origin, point: point, activeMode: activeMode,
      hideRouteByUntap: _hideRouteByUntap, effectiveRoute: rs.effectiveRoute, selectedOption: rs.option,
      selectedRouteIdx: _selectedRouteIdx, previewPts: rs.previewPoints, altPts: rs.alternativeRoutes,
      routeAnim: _routeAnim, participantCoordinator: _partCoord,
      onSelectRouteIndex: (idx) => setState(() => _selectedRouteIdx = idx),
      onFocusIncident: (inc) => _focusIncidentOnBrowse(inc, origin, uid),
      onOpenIncidentDetail: widget.onOpenIncidentDetail,
      onSelectMode: (mode) => _onSelectTravelMode(mode, selectedInc, origin, rs.previewPoints, activeMode),
      onOpenSettings: widget.onOpenSettings, onActivateLocation: widget.onActivateLocation, onTileError: widget.onTileError,
      onOpenLocationFilter: widget.onOpenLocationFilter,
      hasActiveLocationFilter: hasFilter,
      filterRadiusCircle: filterState?.overlayCircle,
      filterPolygonRings: filterState?.boundaryRings ?? const [],
    );
  }

  @override
  Widget build(BuildContext context) {
    final localPoint = widget.position == null ? null : LatLng(widget.position!.latitude, widget.position!.longitude);
    final listenables = <Listenable>[
      if (widget.liveLocation != null) widget.liveLocation!,
      if (widget.coherence != null) widget.coherence!,
      if (widget.responderTracker != null) widget.responderTracker!,
      if (widget.relations != null) widget.relations!,
      if (widget.locationFilter != null) widget.locationFilter!,
    ];
    if (listenables.isEmpty) return _buildMapContent(context, localPoint);
    return ListenableBuilder(listenable: Listenable.merge(listenables), builder: (_, __) => _buildMapContent(context, localPoint));
  }
}
