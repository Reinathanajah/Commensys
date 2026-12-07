import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../../../models/incident.dart';
import '../../../services/auth_session_service.dart';
import '../../../services/live_location_controller.dart';
import '../../../services/location/responder_tracker_controller.dart';
import '../../../services/location_service.dart';
import '../../../services/osrm/route_models.dart';
import '../../../widgets/calls/call_page_exit_item.dart';
import '../../../widgets/map/animated_route_polyline.dart';
import '../../../widgets/map/osm_avatar_pin.dart';
import '../../../widgets/map/osm_map.dart';
import '../map_eta_display.dart';
import '../map_framed_viewport.dart';
import '../map_navigation_helper.dart';
import '../map_nearby_header.dart';
import '../map_overlays.dart';
import '../map_ticket_carousel.dart';
import '../map_travel_mode_bar.dart';
import 'participant_route_coordinator.dart';

List<({LatLng point, String label})> _collectExtraResponderPins(
  ResponderTrackerController? tracker, {
  required bool hide,
}) {
  if (hide || tracker == null) return const [];
  return [
    for (final r in tracker.activeResponders.skip(1))
      if (r.position != null) (point: r.position!, label: r.responderName ?? 'Relawan'),
  ];
}

List<Incident> _resolveViewportIncidents(List<Incident> rawIncidents, Incident? lockedInc) {
  if (rawIncidents.isNotEmpty) return rawIncidents;
  return lockedInc != null ? <Incident>[lockedInc] : const <Incident>[];
}

Widget _buildInteractiveOsmMap({
  required LatLng origin,
  required LatLng? point,
  required List<UserPresencePin> userPins,
  required List<Incident> rawIncidents,
  required Incident? lockedInc,
  required Incident? selectedInc,
  required bool isRouteModeActive,
  required bool hideRouteByUntap,
  required bool reducedMotion,
  required RouteResult? effectiveRoute,
  required List<LatLng> previewPts,
  required List<List<LatLng>> altPts,
  required MapRoutePreviewAnimator routeAnim,
  required ParticipantRouteCoordinator participantCoordinator,
  required ResponderTrackerController? responderTracker,
  required AuthSessionService? authSession,
  required LiveLocationController? liveLocation,
  required Map<String, MapAvatarInfo> directoryAvatars,
  required MapController mapController,
  required ValueChanged<Incident> onFocusIncident,
  required VoidCallback onTileError,
  ({LatLng center, double radiusM, bool hasPolygon})? filterRadiusCircle,
  List<List<LatLng>> filterPolygonRings = const [],
}) {
  final isLocked = lockedInc != null;
  final showLiveTrackerRoute = !hideRouteByUntap && effectiveRoute == null && previewPts.length >= 2;
  final isEstimateRoute = effectiveRoute?.estimateOnly ?? (responderTracker?.snapshot?.estimateOnly ?? false);
  final visibleUsers = isRouteModeActive ? userPins.where((p) => p.isSelf).toList(growable: false) : userPins;
  final hideOtherTakers = isRouteModeActive;
  final hideResponders = hideOtherTakers || isLocked;
  return AnimatedBuilder(
    animation: Listenable.merge([routeAnim.listenable, participantCoordinator, participantCoordinator.animator.listenable]),
    builder: (_, __) => OsmMap(
      center: origin,
      marker: point,
      markerLabel: 'Lokasi perangkat Anda',
      userPins: visibleUsers,
      incidentPins: _resolveViewportIncidents(rawIncidents, lockedInc),
      focusedIncidentId: selectedInc?.id,
      dimUnfocusedIncidents: isRouteModeActive,
      participantPins: hideOtherTakers ? const [] : participantCoordinator.markerPins,
      participantRoutes: hideOtherTakers ? const [] : participantCoordinator.visibleRoutes(reducedMotion: reducedMotion),
      routePoints: showLiveTrackerRoute ? previewPts : routeAnim.visiblePoints(previewPts, isPreviewActive: isRouteModeActive),
      routeIsEstimateOnly: isEstimateRoute,
      alternativeRoutes: altPts,
      responderPoint: hideResponders ? null : responderTracker?.responderPosition,
      responderLabel: responderTracker?.snapshot?.responderName ?? 'Relawan',
      extraResponderPins: _collectExtraResponderPins(responderTracker, hide: hideResponders),
      selfAvatar: resolveSelfMapAvatar(authSession),
      directoryAvatars: directoryAvatars,
      markerAsSelfAvatar: true,
      controller: mapController,
      filterRadiusCircle: filterRadiusCircle,
      filterPolygonRings: filterPolygonRings,
      onTapIncident: (inc) {
        if (!isLocked || inc.id == lockedInc.id) onFocusIncident(inc);
      },
      onUserPan: liveLocation?.markUserMovedMap,
      onTileError: onTileError,
    ),
  );
}

/// Pure viewport builder separating map layer composition from MapScreenBody state orchestration.
Widget buildMapBodyViewport({
  required BuildContext context,
  required LocationAccess? access,
  required Position? position,
  required String? error,
  required bool loading,
  required bool tileFailed,
  required MapController mapController,
  required LiveLocationController? liveLocation,
  required ResponderTrackerController? responderTracker,
  required AuthSessionService? authSession,
  required List<UserPresencePin> userPins,
  required List<Incident> rawIncidents,
  required List<Incident> activeTickets,
  required Incident? lockedInc,
  required Incident? selectedInc,
  required Map<String, MapAvatarInfo> directoryAvatars,
  required String currentLocationAddress,
  required int refreshEpoch,
  required LatLng origin,
  required LatLng? point,
  required String? activeMode,
  required bool hideRouteByUntap,
  required RouteResult? effectiveRoute,
  required RouteOption? selectedOption,
  required int selectedRouteIdx,
  required List<LatLng> previewPts,
  required List<List<LatLng>> altPts,
  required MapRoutePreviewAnimator routeAnim,
  required ParticipantRouteCoordinator participantCoordinator,
  required ValueChanged<int> onSelectRouteIndex,
  required ValueChanged<Incident> onFocusIncident,
  required ValueChanged<Incident> onOpenIncidentDetail,
  required ValueChanged<String> onSelectMode,
  required VoidCallback onOpenSettings,
  required VoidCallback onActivateLocation,
  required VoidCallback onTileError,
  VoidCallback? onOpenLocationFilter,
  bool hasActiveLocationFilter = false,
  ({LatLng center, double radiusM, bool hasPolygon})? filterRadiusCircle,
  List<List<LatLng>> filterPolygonRings = const [],
}) {
  final isLocked = lockedInc != null;
  final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  final isRouteModeActive = activeMode != null && !hideRouteByUntap;
  final blocked = !isLocked && access != LocationAccess.ready && (liveLocation?.currentPoint == null);
  final mapStack = Stack(children: [
    _buildInteractiveOsmMap(
      origin: origin,
      point: point,
      userPins: userPins,
      rawIncidents: rawIncidents,
      lockedInc: lockedInc,
      selectedInc: selectedInc,
      isRouteModeActive: isRouteModeActive,
      hideRouteByUntap: hideRouteByUntap,
      reducedMotion: reducedMotion,
      effectiveRoute: effectiveRoute,
      previewPts: previewPts,
      altPts: altPts,
      routeAnim: routeAnim,
      participantCoordinator: participantCoordinator,
      responderTracker: responderTracker,
      authSession: authSession,
      liveLocation: liveLocation,
      directoryAvatars: directoryAvatars,
      mapController: mapController,
      onFocusIncident: onFocusIncident,
      onTileError: onTileError,
      filterRadiusCircle: filterRadiusCircle,
      filterPolygonRings: filterPolygonRings,
    ),
    ...buildMapOverlays(context: context, blocked: blocked, loading: loading, access: access, error: error, tileFailed: tileFailed, onOpenSettings: onOpenSettings, onActivateLocation: onActivateLocation),
  ]);
  final carousel = MapTicketCarousel(
    incidents: isLocked ? <Incident>[lockedInc] : activeTickets,
    selectedIncidentId: selectedInc?.id,
    currentUserId: authSession?.currentSession?.userId,
    lockNavigation: isLocked,
    routeResult: effectiveRoute,
    selectedRouteIndex: selectedRouteIdx,
    selfAvatar: resolveSelfMapAvatar(authSession),
    directoryAvatars: directoryAvatars,
    onSelectRouteIndex: onSelectRouteIndex,
    onFocusIncident: (inc) {
      if (!isLocked || inc.id == lockedInc.id) onFocusIncident(inc);
    },
    onOpenIncidentDetail: onOpenIncidentDetail,
  );
  return MapFramedViewport(
    topHeader: CallPageExitItem(
      direction: CallExitDirection.left,
      order: 0,
      child: MapNearbyHeader(eventCount: activeTickets.length, currentLocationAddress: currentLocationAddress, refreshEpoch: refreshEpoch),
    ),
    mapLayer: CallPageExitItem(direction: CallExitDirection.right, order: 1, child: mapStack),
    bottomLeftMapMeta: (selectedInc == null || activeMode == null)
        ? null
        : CallPageExitItem(
            direction: CallExitDirection.left,
            order: 2,
            child: MapEtaDisplay(etaS: selectedOption?.etaS, estimateOnly: effectiveRoute?.estimateOnly == true),
          ),
    bottomRightMapActions: CallPageExitItem(
      direction: CallExitDirection.right,
      order: 2,
      child: MapTravelModeBar(
        selectedMode: activeMode,
        onSelectMode: onSelectMode,
        onOpenLocationFilter: onOpenLocationFilter,
        hasActiveLocationFilter: hasActiveLocationFilter,
      ),
    ),
    bottomPanel: CallPageExitItem(direction: CallExitDirection.left, order: 3, child: carousel),
  );
}
