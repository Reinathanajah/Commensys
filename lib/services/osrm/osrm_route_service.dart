import 'package:latlong2/latlong.dart';

import '../api_client.dart';
import '../auth_session_service.dart';
import 'route_models.dart';

export 'route_models.dart';

class OsrmRouteService {
  static const _dist = Distance();
  final ApiClient api;
  final AuthSessionService? authSession;

  OsrmRouteService({ApiClient? api, this.authSession})
    : api = api ?? ApiClient();

  String? get _authHeader => authSession?.currentSession?.authorizationHeader;

  double distanceMeters(LatLng a, LatLng b) => _dist.as(LengthUnit.Meter, a, b);

  Future<RouteResult> fetchRoutePreview({
    required String incidentId,
    required LatLng origin,
  }) async {
    final auth = _authHeader;
    final data = (auth != null && auth.isNotEmpty)
        ? await api.fetchVolunteerRoutePreview(
            incidentId: incidentId,
            fromLat: origin.latitude,
            fromLng: origin.longitude,
            authorizationHeader: auth,
          )
        : await api.fetchRoutes(
            fromLat: origin.latitude,
            fromLng: origin.longitude,
            incidentId: incidentId,
          );
    return RouteResult.fromJson(data);
  }

  Future<RouteResult> fetchEtaRoute({
    required String incidentId,
    required LatLng origin,
  }) async {
    final data = await api.fetchEta(
      incidentId: incidentId,
      fromLatitude: origin.latitude,
      fromLongitude: origin.longitude,
      authorizationHeader: _authHeader ?? '',
    );
    return RouteResult.fromJson(data);
  }

  Future<ResponderLocationSnapshot> fetchResponderLocation({
    required String incidentId,
  }) async {
    final auth = _authHeader ?? '';
    final data = await api.fetchResponderLocation(
      incidentId: incidentId,
      authorizationHeader: auth,
    );
    return ResponderLocationSnapshot.fromJson(data);
  }
}
