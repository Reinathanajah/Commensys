import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/map/map_camera_and_avatars.dart';
import 'package:commencys/screens/map/map_screen_body.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:commencys/widgets/map/animated_route_polyline.dart';
import 'package:commencys/widgets/map/osm_map.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

AuthSessionService _nonParticipantSession(ApiClient api) {
  final svc = AuthSessionService(api: api, inMemoryOnly: true);
  svc.sessionNotifier.value = const AuthSession(
    userId: 'usr_viewer_b',
    username: 'viewerb',
    displayName: 'Viewer B',
    role: 'volunteer',
    roleOrDefault: 'volunteer',
    verified: true,
    accessToken: 'tok-viewer-b',
  );
  return svc;
}

Incident _hendraAcceptedEvent() => Incident(
      id: 'LAI1904HE',
      title: 'Dahan Pohon Menjuntai',
      description: 'Ranting besar menyentuh kabel jaringan.',
      category: 'other',
      urgency: 'P4',
      status: 'accepted',
      latitude: -6.368,
      longitude: 106.822,
      createdAt: DateTime.utc(2026, 11, 19, 3, 32),
      reporterRef: 'usr_seed_he',
      reporterName: 'Hendra Wijaya',
      acceptedBy: 'usr_reinathan_ezkhiel',
      acceptedVolunteers: const ['usr_reinathan_ezkhiel', 'usr_vol_nadia_kusuma'],
    );

void main() {
  test('sliceRoutePolylineByProgress snakes smoothly from origin and clears at 0.0', () {
    const pts = <LatLng>[LatLng(-6.360, 106.820), LatLng(-6.364, 106.821), LatLng(-6.368, 106.822)];
    expect(sliceRoutePolylineByProgress(pts, 0.0), isEmpty);
    final mid = sliceRoutePolylineByProgress(pts, 0.5);
    expect(mid.first, pts.first);
    expect(mid.last.latitude, closeTo(-6.364, 0.0005));
    expect(sliceRoutePolylineByProgress(pts, 1.0), equals(pts));
    final back = sliceRoutePolylineByProgress(pts, 0.25);
    expect(back.first, pts.first);
    expect(back.last.latitude, greaterThan(mid.last.latitude));
  });

  test('computeOptimalRouteZoom adapts flexibly for short and long inter-city routes', () {
    final shortZoom = computeOptimalRouteZoom(LatLngBounds(const LatLng(-6.365, 106.824), const LatLng(-6.368, 106.822)));
    final longZoom = computeOptimalRouteZoom(LatLngBounds(const LatLng(-6.200, 106.700), const LatLng(-6.900, 107.600)));
    expect(shortZoom, greaterThan(longZoom));
    expect(longZoom, inInclusiveRange(4.5, 12.0));
  });

  testWidgets('Unregistered viewer browses event with no line, taps mode -> snakes navy route from origin, untaps -> retracts reverse and hides', (tester) async {
    final mockHttp = MockClient((req) async {
      final profile = req.url.queryParameters['profile'] ?? 'driving';
      final pts = profile == 'driving'
          ? '[[-6.36,106.83],[-6.364,106.826],[-6.368,106.822]]'
          : '[[-6.36,106.83],[-6.363,106.828],[-6.368,106.822]]';
      return http.Response(
        '{"source":"osrm","profile":"$profile","estimate_only":false,"arrived":false,"distance_m":1450,"eta_s":${profile == 'driving' ? 600 : 1200},"routes":[{"index":0,"distance_m":1450,"eta_s":${profile == 'driving' ? 600 : 1200},"points":$pts}]}',
        200,
      );
    });
    final api = ApiClient(client: mockHttp);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MapScreenBody(
            access: LocationAccess.denied,
            position: null,
            error: null,
            loading: false,
            tileFailed: false,
            mapController: MapController(),
            api: api,
            authSession: _nonParticipantSession(api),
            fallbackIncidents: [_hendraAcceptedEvent()],
            onOpenIncidentDetail: (_) {},
            onOpenSettings: () {},
            onActivateLocation: () {},
            onTileError: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Non-participant viewing event starts with ALL 3 transport icons untapped and NO polyline/ETA clutter
    Icon iconOf(String key) => tester.widget<Icon>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(Icon)));
    expect(iconOf('map_mode_walk_btn').size, 22.0);
    expect(iconOf('map_mode_car_btn').size, 22.0);
    expect(iconOf('map_mode_motor_btn').size, 22.0);
    expect(find.byType(PolylineLayer), findsNothing);
    expect(find.byKey(const Key('map_eta_display')), findsNothing);

    // 2. Tapping Car initiates forward snake fill-in from user origin -> event pin in thick Navy Blue
    await tester.tap(find.byKey(const Key('map_mode_car_btn')));
    await tester.pump();
    expect(iconOf('map_mode_car_btn').size, 28.0);
    await tester.pump(const Duration(milliseconds: 340));
    final midPts = List<LatLng>.from(tester.widget<OsmMap>(find.byType(OsmMap)).routePoints);
    expect(midPts.length, greaterThanOrEqualTo(2));
    expect(midPts.last.latitude, greaterThan(-6.368));
    await tester.pumpAndSettle();
    final fullPts = List<LatLng>.from(tester.widget<OsmMap>(find.byType(OsmMap)).routePoints);
    expect(fullPts.last.latitude, closeTo(-6.368, 0.0001));
    expect(find.byKey(const Key('map_eta_display')), findsOneWidget);
    final poly = tester.widget<PolylineLayer>(find.byType(PolylineLayer)).polylines.first;
    expect(poly.color, AppTokens.navyCanvasMid);
    expect(poly.strokeWidth, 6.0);

    // 3. Tapping Car again untaps it, retracts polyline in reverse toward origin, and removes route & ETA
    await tester.tap(find.byKey(const Key('map_mode_car_btn')));
    await tester.pump();
    expect(iconOf('map_mode_car_btn').size, 22.0);
    expect(find.byKey(const Key('map_eta_display')), findsNothing);
    await tester.pump(const Duration(milliseconds: 240));
    final retractPts = List<LatLng>.from(tester.widget<OsmMap>(find.byType(OsmMap)).routePoints);
    expect(retractPts.length, greaterThanOrEqualTo(2));
    expect(retractPts.last.latitude, greaterThan(fullPts.last.latitude));
    await tester.pumpAndSettle();
    expect(find.byType(PolylineLayer), findsNothing);
    expect(tester.widget<OsmMap>(find.byType(OsmMap)).routePoints, isEmpty);
  });
}
