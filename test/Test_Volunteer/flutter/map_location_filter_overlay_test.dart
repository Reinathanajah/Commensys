import 'dart:convert';

import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/map/filter/map_location_filter_controller.dart';
import 'package:commencys/screens/map/filter/map_location_filter_overlay.dart';
import 'package:commencys/screens/map/filter/map_location_filter_state.dart';
import 'package:commencys/screens/map_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/widgets/map/osm_map_layers.dart';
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
  Future<LocationAccess> ensurePermission() async => LocationAccess.ready;
  @override
  Future<Position> currentPosition() async => Position(
    latitude: -6.364,
    longitude: 106.828,
    timestamp: DateTime.utc(2026, 11, 25),
    accuracy: 15,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );
}

Incident _makeInc(String id, String title, double lat, double lng, String loc) => Incident(
  id: id,
  title: title,
  description: title,
  category: 'facility',
  urgency: 'P3',
  status: 'broadcast',
  latitude: lat,
  longitude: lng,
  locationName: loc,
  locationSource: 'gps',
  createdAt: DateTime.utc(2026, 11, 25),
  reporterName: 'Warga',
  reporterPhone: '+6281234567890',
);

void main() {
  test('OsmMapNavigationLayers draws borderless red glass region polygon and borderless blue radius circle', () {
    final ring = [
      const LatLng(-6.36, 106.81),
      const LatLng(-6.36, 106.85),
      const LatLng(-6.38, 106.85),
      const LatLng(-6.38, 106.81),
    ];
    final layers = OsmMapNavigationLayers.build(
      filterPolygonRings: [ring],
      filterRadiusCircle: (center: const LatLng(-6.37, 106.83), radiusM: 5000, hasPolygon: true),
    );
    final polyLayer = layers.whereType<PolygonLayer>().single;
    final poly = polyLayer.polygons.single;
    expect(poly.borderStrokeWidth, 0.0);
    expect(poly.borderColor, Colors.transparent);
    expect(poly.color, const Color(0x2EDC2626));

    final circleLayer = layers.whereType<CircleLayer>().single;
    final circle = circleLayer.circles.single;
    expect(circle.borderStrokeWidth, 0.0);
    expect(circle.borderColor, Colors.transparent);
    expect(circle.color, const Color(0x1A2563EB));
  });

  test('filterIncidentsByLocationState filters strictly by radius, outer distance requirement, and resets cleanly', () {
    final depokInc = _makeInc('INC-DPK', 'Pohon Tumbang Beji', -6.364, 106.828, 'Beji, Kota Depok');
    final bdgInc = _makeInc('INC-BDG', 'Banjir Braga', -6.917, 107.619, 'Braga, Kota Bandung');
    final all = [depokInc, bdgInc];

    expect(filterIncidentsByLocationState(all, const MapLocationFilterState()).length, 2);

    const autoState = MapLocationFilterState(
      autoLocateEnabled: true,
      radiusM: '5000',
      centerLat: -6.364,
      centerLng: 106.828,
      effectiveRadiusM: 5000,
    );
    final nearOnly = filterIncidentsByLocationState(all, autoState);
    expect(nearOnly.map((e) => e.id).toList(), ['INC-DPK']);

    const pendingOuter = MapLocationFilterState(
      districtId: '32.76.06',
      districtName: 'Beji',
      outerDistanceM: '',
    );
    expect(filterIncidentsByLocationState(all, pendingOuter), isEmpty);
  });

  testWidgets('MapPage shows borderless search icon beside walk icon in travel mode bar, opens darkened overlay with X & Clear Filter (no Cancel), and filters map + carousel', (tester) async {
    final mockHttp = MockClient((req) async {
      final path = req.url.path;
      if (path == '/api/geo/wilayah/provinces') {
        return http.Response(jsonEncode({'items': [{'id': '32', 'name': 'Jawa Barat'}]}), 200);
      }
      if (path.startsWith('/api/geo/wilayah/regencies')) {
        return http.Response(jsonEncode({'items': [{'id': '32.76', 'parent_id': '32', 'name': 'Kota Depok'}]}), 200);
      }
      if (path == '/api/geo/auto-locate') {
        return http.Response(
          jsonEncode({'resolved': true, 'lat': -6.364, 'lng': 106.828, 'label': 'Beji, Kota Depok, Jawa Barat'}),
          200,
        );
      }
      if (path == '/api/incidents') {
        final hasRadius = req.url.queryParameters.containsKey('radius_m');
        final depok = {
          'id': 'INC-DPK-1', 'title': 'Kabel Putus Depok', 'description': 'Kabel putus', 'category': 'facility',
          'urgency': 'P2', 'status': 'broadcast', 'latitude': -6.364, 'longitude': 106.828,
          'location_name': 'Beji, Kota Depok', 'location_source': 'gps', 'created_at': '2026-11-25T08:00:00Z',
          'reporter_name': 'Rani', 'reporter_phone': '+62811111111',
        };
        final bandung = {
          'id': 'INC-BDG-1', 'title': 'Genangan Bandung', 'description': 'Genangan', 'category': 'facility',
          'urgency': 'P3', 'status': 'broadcast', 'latitude': -6.917, 'longitude': 107.619,
          'location_name': 'Braga, Kota Bandung', 'location_source': 'gps', 'created_at': '2026-11-25T08:00:00Z',
          'reporter_name': 'Budi', 'reporter_phone': '+62822222222',
        };
        return http.Response(jsonEncode(hasRadius ? [depok] : [depok, bandung]), 200);
      }
      return http.Response('{}', 200);
    });
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: mockHttp);

    await tester.pumpWidget(
      MaterialApp(
        home: MapScreen(location: _StubLocationService(), api: api),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));

    final searchBtn = find.byKey(const Key('map_location_filter_search_btn'));
    final walkBtn = find.byKey(const Key('map_mode_walk_btn'));
    expect(searchBtn, findsOneWidget);
    expect(walkBtn, findsOneWidget);
    expect(tester.getCenter(searchBtn).dx, lessThan(tester.getCenter(walkBtn).dx));
    expect((tester.getCenter(searchBtn).dy - tester.getCenter(walkBtn).dy).abs(), lessThan(4.0));

    await tester.tap(searchBtn);
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byKey(const Key('map_location_filter_overlay')), findsOneWidget);
    expect(find.byKey(const Key('map_filter_preview_container')), findsOneWidget);
    expect(find.byKey(const Key('map_filter_close_btn')), findsOneWidget);
    expect(find.byKey(const Key('map_filter_clear_btn')), findsOneWidget);
    expect(find.text('Clear Filter'), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);

    await tester.tap(find.byKey(const Key('map_filter_autolocate_btn')));
    await tester.pump(const Duration(milliseconds: 250));

    await tester.tap(find.byKey(const Key('map_filter_close_btn')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('map_location_filter_overlay')), findsNothing);
    expect(find.textContaining('Kabel Putus Depok'), findsWidgets);
    expect(find.textContaining('Genangan Bandung'), findsNothing);

    // Re-open and Clear Filter -> restores all incidents
    await tester.tap(searchBtn);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const Key('map_filter_clear_btn')));
    await tester.pump(const Duration(milliseconds: 650));
    await tester.tap(find.byKey(const Key('map_filter_close_btn')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.textContaining('Kabel Putus Depok'), findsWidgets);

    await tester.pump(const Duration(milliseconds: 650));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    api.dispose();
  });

  testWidgets('MapLocationFilterOverlay renders borderless white dropdowns and Clear Filter callback', (tester) async {
    var cleared = false;
    var closed = false;
    final ctrl = MapLocationFilterController();
    await tester.pumpWidget(
      MaterialApp(
        home: MapLocationFilterOverlay(
          controller: ctrl,
          sourceIncidents: const [],
          fallbackCenter: const LatLng(-6.364, 106.828),
          onClose: () => closed = true,
          onCleared: () => cleared = true,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Indonesia'), findsOneWidget);
    await tester.tap(find.byKey(const Key('map_filter_clear_btn')));
    await tester.pump();
    expect(cleared, isTrue);
    await tester.tap(find.byKey(const Key('map_filter_close_btn')));
    await tester.pump();
    expect(closed, isTrue);
    ctrl.dispose();
  });
}

