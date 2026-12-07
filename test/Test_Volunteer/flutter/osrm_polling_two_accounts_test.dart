import 'dart:convert';

import 'package:commencys/models/assignment_offer.dart';
import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/map_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location/responder_tracker_controller.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/services/location/navigation_polling_controller.dart';
import 'package:commencys/services/notifications/home_widget_platform_bridge.dart';
import 'package:commencys/widgets/map/osm_map.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

class _StubLocationService extends LocationService {
  @override
  Future<LocationAccess> checkAccess() async => LocationAccess.ready;

  @override
  Future<Position> currentPosition() async => Position(
        longitude: 106.827,
        latitude: -6.365,
        timestamp: DateTime.now(),
        accuracy: 8.0,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0,
      );
}

Future<AuthSessionService> _loggedSession(ApiClient api, String id, String role, String name) async {
  final auth = AuthSessionService(api: api, inMemoryOnly: true);
  auth.sessionNotifier.value = AuthSession(
    userId: id,
    username: id,
    displayName: name,
    role: role,
    roleOrDefault: role,
    verified: true,
    accessToken: 'tok-$id',
  );
  return auth;
}

void main() {
  test('NavigationPollingController switches 10s stationary <-> 4s moving, enforces cooldown, and stops at <=25m', () async {
    int presencePosts = 0;
    int stepCalls = 0;
    final mockClient = MockClient((req) async {
      if (req.url.path == '/api/presence/location') {
        presencePosts += 1;
        return http.Response(jsonEncode({'user_id': 'vol1', 'is_online': true}), 200);
      }
      if (req.url.path == '/api/eta') {
        stepCalls += 1;
        final arrived = stepCalls >= 3;
        final dist = arrived ? 18.0 : 420.0;
        return http.Response(
          jsonEncode({
            'incident_id': 'inc-1',
            'distance_m': dist,
            'eta_s': arrived ? 2.0 : 55.0,
            'source': 'osrm',
            'estimate_only': false,
            'arrived': arrived,
            'routes': [
              {
                'index': 0,
                'distance_m': dist,
                'eta_s': arrived ? 2.0 : 55.0,
                'points': [
                  [-6.360, 106.820],
                  [-6.362, 106.824],
                  [-6.365, 106.827],
                ],
                'steps': [
                  {'name': 'Jl. Margonda', 'distance_m': 300, 'eta_s': 40, 'maneuver_type': 'turn', 'modifier': 'right'}
                ],
              }
            ],
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final api = ApiClient(baseUrl: 'http://localhost:8000', client: mockClient);
    final auth = await _loggedSession(api, 'vol1', 'volunteer', 'Ahmad');
    var arrivedCalled = false;
    final ctrl = NavigationPollingController(
      api: api,
      authSession: auth,
      movingInterval: const Duration(seconds: 4),
      stationaryInterval: const Duration(seconds: 10),
      presenceCooldown: const Duration(seconds: 60),
      onArrived: () => arrivedCalled = true,
    );

    ctrl.start(
      incidentId: 'inc-1',
      destination: const LatLng(-6.365, 106.827),
      initialOrigin: const LatLng(-6.360, 106.820),
      accepted: true,
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(ctrl.isMoving, isFalse);
    expect(ctrl.currentInterval, const Duration(seconds: 10));
    expect(ctrl.isPolling, isTrue);
    expect(presencePosts, 1);

    // Move > 8m -> switches to 4s moving interval, while cooldown blocks rapid duplicate presence upload
    ctrl.updateOrigin(const LatLng(-6.361, 106.821));
    await ctrl.pollNow();
    expect(ctrl.isMoving, isTrue);
    expect(ctrl.currentInterval, const Duration(seconds: 4));
    expect(presencePosts, 1);

    // Next simulation step triggers arrived <= 25m and cancels timer cleanly
    await ctrl.advanceSimulationStep(totalSteps: 2);
    expect(ctrl.arrived, isTrue);
    expect(arrivedCalled, isTrue);
    expect(ctrl.isPolling, isFalse);

    ctrl.dispose();
    expect(ctrl.isPolling, isFalse);
    api.dispose();
  });

  testWidgets('Two-account flow: Volunteer OsmMap OSRM route & Reporter live responder tracker', (tester) async {
    final mockClient = MockClient((req) async {
      if (req.url.path == '/api/volunteer/tasks/inc-2/route-preview') {
        return http.Response(
          jsonEncode({
            'incident_id': 'inc-2',
            'distance_m': 810.0,
            'eta_s': 110.0,
            'source': 'osrm',
            'estimate_only': false,
            'routes': [
              {
                'index': 0,
                'distance_m': 810.0,
                'eta_s': 110.0,
                'points': [
                  [-6.360, 106.820],
                  [-6.363, 106.824],
                  [-6.365, 106.827],
                ],
                'steps': [
                  {'name': 'Jl. Akses UI', 'distance_m': 810, 'eta_s': 110, 'maneuver_type': 'depart', 'modifier': ''}
                ],
              },
              {
                'index': 1,
                'distance_m': 950.0,
                'eta_s': 140.0,
                'points': [
                  [-6.360, 106.820],
                  [-6.365, 106.827],
                ],
                'steps': [],
              },
            ],
          }),
          200,
        );
      }
      if (req.url.path == '/api/incidents/inc-2/responder-location') {
        return http.Response(
          jsonEncode({
            'incident_id': 'inc-2',
            'assigned': true,
            'online': true,
            'responder_name': 'Ahmad (Relawan)',
            'latitude': -6.363,
            'longitude': 106.824,
            'distance_m': 320.0,
            'eta_s': 65.0,
            'arrived': false,
            'points': [
              [-6.363, 106.824],
              [-6.365, 106.827],
            ],
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    final api = ApiClient(baseUrl: 'http://localhost:8000', client: mockClient);
    final volAuth = await _loggedSession(api, 'usr_vol_ahmad', 'volunteer', 'Ahmad (Relawan)');
    final repAuth = await _loggedSession(api, 'usr_wahibjosh', 'reporter', 'Wahib Josh');
    final volLive = LiveLocationController(
      locationService: _StubLocationService(),
      api: api,
      authSession: volAuth,
      enablePositionStream: false,
    );
    await volLive.setManualPoint(const LatLng(-6.360, 106.820));
    final navCtrl = NavigationPollingController(api: api, authSession: volAuth, liveLocation: volLive);

    final offer = AssignmentOffer(
      id: 'off-1',
      incidentId: 'inc-2',
      offeredAt: DateTime.now(),
      volunteerRef: 'usr_vol_ahmad',
      incident: Incident(
        id: 'inc-2',
        title: 'Kecelakaan Gerbang UI',
        description: 'Butuh bantuan cepat',
        category: 'accident',
        urgency: 'P1',
        status: 'offered',
        latitude: -6.365,
        longitude: 106.827,
        locationName: 'Gerbang Utama',
        createdAt: DateTime.now(),
      ),
      distanceM: 810,
      etaMinutes: 2,
    );

    navCtrl.start(
      incidentId: offer.incidentId,
      destination: LatLng(offer.incident.latitude, offer.incident.longitude),
      accepted: false,
    );
    await tester.pump(const Duration(milliseconds: 30));
    expect(navCtrl.routeResult?.routes.length, 2);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OsmMap(
            center: const LatLng(-6.363, 106.824),
            marker: LatLng(offer.incident.latitude, offer.incident.longitude),
            routePoints: navCtrl.routeResult?.routes.first.points ?? const [],
            alternativeRoutes: [if ((navCtrl.routeResult?.routes.length ?? 0) > 1) navCtrl.routeResult!.routes[1].points],
            onTileError: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(OsmMap), findsOneWidget);
    expect(find.byType(PolylineLayer), findsOneWidget);

    navCtrl.dispose();

    final osNotifs = <({String title, String body})>[];
    HomeWidgetPlatformBridge.debugResponderNotificationSink = (title, body) async {
      osNotifs.add((title: title, body: body));
    };
    addTearDown(() => HomeWidgetPlatformBridge.debugResponderNotificationSink = null);

    final tracker = ResponderTrackerController(api: api, authSession: repAuth);
    tracker.start('inc-2');
    await tester.pumpWidget(
      MaterialApp(
        home: MapScreen(
          location: _StubLocationService(),
          responderTracker: tracker,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.textContaining('Ahmad (Relawan) menuju lokasi'), findsNothing);
    expect(osNotifs.any((n) => n.body == 'Ahmad (Relawan) menuju lokasi'), isTrue);
    expect(find.byType(PolylineLayer), findsOneWidget);

    tracker.dispose();
    api.dispose();
  });
}
