import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/map/map_route_estimator.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commensys_dummy/services/location/navigation_step_simulator.dart';
import 'package:commencys/services/osrm/osrm_route_service.dart';
import 'package:commencys/services/osrm/route_prefetch_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'helpers/navigation_fakes.dart';

void main() {
  test('RouteResult, RouteOption & ResponderLocationSnapshot parse primary, fallback & responder telemetry', () {
    final fallbackOnly = RouteResult.fromJson({
      'distance_m': 510,
      'eta_s': 64,
      'points': [
        [-6.36, 106.82],
        [-6.364, 106.826],
      ],
      'arrived': false,
    });
    expect(fallbackOnly.source, 'straight_line_stub');
    expect(fallbackOnly.routes.length, 1);
    expect(fallbackOnly.selectedRoute(5)?.distanceM, 510.0);
    expect(fallbackOnly.selectedRoute(0)?.points.length, 2);

    final snap = ResponderLocationSnapshot.fromJson({
      'assigned': true,
      'online': true,
      'arrived': false,
      'responder_name': 'Relawan Uji',
      'latitude': -6.362,
      'longitude': 106.823,
      'distance_m': 280,
      'eta_s': 42,
      'estimate_only': true,
      'route_source': 'straight_line_fallback',
      'location_source': 'simulated',
      'points': [
        [-6.362, 106.823],
        [-6.365, 106.827],
      ],
    });
    expect(snap.assigned, isTrue);
    expect(snap.responderName, 'Relawan Uji');
    expect(snap.position, const LatLng(-6.362, 106.823));
    expect(snap.points.length, 2);
    expect(snap.estimateOnly, isTrue);
    expect(snap.routeSource, 'straight_line_fallback');
    expect(snap.isSimulated, isTrue);

    final cache = RoutePrefetchCache();
    final estNonStraight = RouteResult.fromJson({
      'source': 'dynamic_multimodal_corridor',
      'estimate_only': true,
      'arrived': false,
      'distance_m': 500,
      'eta_s': 60,
      'points': [[-6.36, 106.82], [-6.364, 106.826]],
    });
    expect(RoutePrefetchCache.isCacheableRoadRoute(estNonStraight), isFalse);
    cache.put('inc-est', const LatLng(-6.36, 106.82), 'foot', estNonStraight);
    expect(cache.getCached('inc-est', const LatLng(-6.36, 106.82), 'foot'), isNull);

    final instant = buildInstantRouteEstimate(
      origin: const LatLng(-6.36, 106.82),
      incident: Incident(
        id: 'inc-est', title: 'Test', description: 'D', category: 'other',
        urgency: 'P2', status: 'broadcast', latitude: -6.37, longitude: 106.83,
        createdAt: DateTime.utc(2026),
      ),
      profile: 'motorcycle',
    );
    expect(instant.estimateOnly, isTrue);
    expect(instant.routes.first.points.length, 2);
    expect(instant.routes.first.steps, isEmpty);
  });

  test('NavigationStepSimulator interpolates along polyline & clamps boundary cases cleanly', () {
    expect(NavigationStepSimulator.interpolateStep(const [], stepIndex: 1), isNull);
    expect(NavigationStepSimulator.interpolateStep(const [LatLng(-6.36, 106.82)], stepIndex: 1), const LatLng(-6.36, 106.82));
    expect(NavigationStepSimulator.interpolateStep(const [LatLng(-6.36, 106.82), LatLng(-6.38, 106.84)], stepIndex: 1, totalSteps: 0), const LatLng(-6.38, 106.84));

    const pts = [LatLng(-6.36, 106.82), LatLng(-6.38, 106.84)];
    final mid = NavigationStepSimulator.interpolateStep(pts, stepIndex: 1, totalSteps: 2)!;
    expect(mid.latitude, closeTo(-6.37, 1e-6));
    expect(mid.longitude, closeTo(106.83, 1e-6));
    expect(NavigationStepSimulator.interpolateStep(pts, stepIndex: 9, totalSteps: 2), pts.last);
  });

  test('OsrmRouteService & ApiAdminUserEndpoints route unauth vs auth & dummy CRUD accurately', () async {
    final state = <String, dynamic>{};
    final api = buildIntegrate04Api(state);
    final anonRoutes = OsrmRouteService(api: api);

    final publicRes = await anonRoutes.fetchRoutePreview(incidentId: 'inc-1', origin: const LatLng(-6.36, 106.82));
    expect(publicRes.source, 'osrm');
    expect(state['calls'], contains('GET /api/routes'));

    final adminAuth = makeInt04Session(api, userId: 'usr_adm_test01', role: 'admin', name: 'The-Chosen-One');
    final authHeader = adminAuth.currentSession!.authorizationHeader;
    final created = await api.createDummyUser(
      authorizationHeader: authHeader,
      username: 'dummy_dart_04',
      password: 'secret',
      displayName: 'Dummy Dart 04',
      initialLat: -6.36,
      initialLng: 106.82,
    );
    expect(created['id'], 'usr_dummy_1');

    final listed = await api.fetchDummyUsers(authorizationHeader: authHeader, role: 'volunteer');
    expect(listed.length, 1);

    final patched = await api.updateDummyUser(
      authorizationHeader: authHeader,
      userId: 'usr_dummy_1',
      displayName: 'Dummy Updated',
    );
    expect(patched['display_name'], 'Dummy Updated');

    final deleted = await api.deleteDummyUser(authorizationHeader: authHeader, userId: 'usr_dummy_1');
    expect(deleted['status'], 'deleted');
    expect(await api.fetchDummyUsers(authorizationHeader: authHeader), isEmpty);

    adminAuth.dispose();
    api.dispose();
  });
}
