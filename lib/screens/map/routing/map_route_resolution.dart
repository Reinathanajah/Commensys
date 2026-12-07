import 'package:latlong2/latlong.dart';

import '../../../models/incident.dart';
import '../../../services/live_location_controller.dart';
import '../../../services/osrm/route_models.dart';
import '../../../services/osrm/route_prefetch_cache.dart';
import '../../../services/relations/user_relations_controller.dart';
import '../../../widgets/alerts/lapis_legit_stripes.dart';
import '../../../widgets/map/animated_route_polyline.dart';
import '../map_overlays.dart';
import '../map_route_estimator.dart';

typedef ResolvedMapEntities = ({
  List<UserPresencePin> userPins,
  List<Incident> rawIncidents,
  List<Incident> activeTickets,
  Incident? lockedInc,
  Incident? selectedInc,
});

ResolvedMapEntities resolveMapEntities({
  required LiveLocationController? liveLocation,
  required LatLng? localPoint,
  required List<Incident>? coherenceIncidents,
  required List<Incident> fallbackIncidents,
  required UserRelationsController? relations,
  required String? userId,
  required String? selectedIncidentId,
}) {
  final allPins = buildMapUserPins(liveLocation, localPoint);
  final userPins = relations == null ? allPins : allPins.where((p) => !relations.isCallBlockedWith(p.userId)).toList();
  final src = (coherenceIncidents != null && coherenceIncidents.isNotEmpty) ? coherenceIncidents : fallbackIncidents;
  final rawIncidents = relations == null ? src : src.where((i) => !relations.isAuthorHidden(i.reporterRef)).toList();
  final activeTickets = rawIncidents
      .where((i) => i.status != 'cancelled' && (i.deduplicatedInto ?? '').trim().isEmpty)
      .toList();
  final lockedInc = findActiveAcceptedIncident(activeTickets, userId);
  final selectedInc = lockedInc ?? (activeTickets.where((i) => i.id == selectedIncidentId).firstOrNull ?? activeTickets.firstOrNull);
  return (userPins: userPins, rawIncidents: rawIncidents, activeTickets: activeTickets, lockedInc: lockedInc, selectedInc: selectedInc);
}

typedef ResolvedMapRouteState = ({
  RouteResult? effectiveRoute,
  RouteOption? option,
  List<LatLng> previewPoints,
  List<List<LatLng>> alternativeRoutes,
});

/// Computes effective preview geometry for the active travel mode or active responder tracking.
ResolvedMapRouteState resolveMapRouteViewState({
  required Incident? selectedInc,
  required String? activeMode,
  required LatLng origin,
  required RoutePrefetchCache routeCache,
  required RouteResult? ticketRoute,
  required int selectedRouteIdx,
  required List<LatLng> trackerPoints,
  required List<List<LatLng>> additionalResponderRoutes,
  required bool hasUserSelectedRoute,
  required bool hideRouteByUntap,
}) {
  if (!hideRouteByUntap && !hasUserSelectedRoute && trackerPoints.length >= 2) {
    return (
      effectiveRoute: null,
      option: null,
      previewPoints: trackerPoints,
      alternativeRoutes: additionalResponderRoutes,
    );
  }
  if (selectedInc == null || activeMode == null) {
    return (effectiveRoute: null, option: null, previewPoints: const <LatLng>[], alternativeRoutes: const <List<LatLng>>[]);
  }
  final cached = routeCache.getCached(selectedInc.id, origin, activeMode);
  final effective = (cached != null && !cached.estimateOnly)
      ? cached
      : ((ticketRoute != null && ticketRoute.profile == activeMode)
          ? ticketRoute
          : (cached ?? buildInstantRouteEstimate(origin: origin, incident: selectedInc, profile: activeMode)));
  final opt = effective.selectedRoute(selectedRouteIdx);
  return (
    effectiveRoute: effective,
    option: opt,
    previewPoints: opt?.points ?? const <LatLng>[],
    alternativeRoutes: const <List<LatLng>>[],
  );
}

bool shouldAutoArmWalkForIncident(Incident? selectedInc, String? userId) =>
    selectedInc != null && isUserRegisteredOnIncident(selectedInc, userId);
