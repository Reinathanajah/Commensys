import 'package:latlong2/latlong.dart';

import '../../models/incident.dart';
import '../../services/osrm/route_models.dart';

const _haversine = Distance();

const String kMapTravelModeWalk = 'foot';
const String kMapTravelModeCar = 'driving';
const String kMapTravelModeMotor = 'motorcycle';

String normalizeMapTravelMode(String? raw) {
  final clean = (raw ?? kMapTravelModeWalk).trim().toLowerCase();
  if (clean == 'driving' || clean == 'car' || clean == 'mobil' || clean == 'auto') return kMapTravelModeCar;
  if (clean == 'motorcycle' || clean == 'motor' || clean == 'two_wheeler') return kMapTravelModeMotor;
  return kMapTravelModeWalk;
}

/// Builds an immediate 2-point straight-line geodesic placeholder while `/api/routes` resolves real road geometry.
RouteResult buildInstantRouteEstimate({
  required LatLng origin,
  required Incident incident,
  String profile = kMapTravelModeWalk,
}) {
  final mode = normalizeMapTravelMode(profile);
  final dest = LatLng(incident.latitude, incident.longitude);
  final rawM = _haversine.as(LengthUnit.Meter, origin, dest);
  final speedMps = mode == kMapTravelModeWalk ? 1.39 : (mode == kMapTravelModeMotor ? 10.56 : 8.33);
  final primaryEtaS = rawM <= 0 ? 0.0 : (rawM / speedMps).clamp(1.0, 86400.0);

  final routes = <RouteOption>[
    RouteOption(
      index: 0,
      distanceM: rawM,
      etaS: primaryEtaS,
      points: <LatLng>[origin, dest],
      steps: const <RouteStep>[],
    ),
  ];
  return RouteResult(
    source: 'straight_line_estimate',
    profile: mode,
    estimateOnly: true,
    arrived: rawM <= 25.0,
    routes: routes,
  );
}

bool shouldHydrateTicketRoute({
  required String key,
  required String? lastKey,
  required LatLng origin,
  required LatLng? lastOrigin,
  required DateTime? lastFetchedAt,
}) {
  if (lastKey != key || lastOrigin == null || lastFetchedAt == null) return true;
  final movedM = _haversine.as(LengthUnit.Meter, lastOrigin, origin);
  if (movedM < 8.0) return false;
  if (movedM >= 40.0) return true;
  return DateTime.now().difference(lastFetchedAt) >= const Duration(seconds: 3);
}
