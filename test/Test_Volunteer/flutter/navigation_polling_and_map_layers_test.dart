import 'dart:async';

import 'package:commencys/screens/map/map_eta_display.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location/navigation_polling_controller.dart';
import 'package:commencys/services/location/responder_tracker_controller.dart';
import 'package:commencys/services/osrm/osrm_route_service.dart';
import 'package:commencys/widgets/map/osm_map.dart';
import 'package:commencys/widgets/map/responder_tracking_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'helpers/navigation_fakes.dart';

void main() {
  test(
    'NavigationPollingController coalesces in-flight polls, listens to GPS stream, handles errors & stops <= 25m',
    () async {
      final gate = Completer<void>();
      final state = <String, dynamic>{'etaGate': gate, 'arriveOnEtaStep': 3};
      final api = buildIntegrate04Api(state);
      final auth = makeInt04Session(api);
      final locSvc = FakeInt04LocationService();
      final liveLoc = LiveLocationController(
        locationService: locSvc,
        api: api,
        authSession: auth,
        enablePositionStream: true,
      );
      await liveLoc.acquireInitialPosition();

      int arrivedCount = 0;
      final ctrl = NavigationPollingController(
        api: api,
        authSession: auth,
        liveLocation: liveLoc,
        movingInterval: const Duration(seconds: 4),
        stationaryInterval: const Duration(seconds: 10),
        presenceCooldown: const Duration(seconds: 60),
        onArrived: () => arrivedCount += 1,
      );

      // 1) Coalesces concurrent pollNow while first HTTP request is pending
      (state['calls'] as List).clear();
      (state['presencePayloads'] as List).clear();
      ctrl.start(
        incidentId: 'inc-04',
        destination: const LatLng(-6.365, 106.827),
        accepted: true,
      );
      await ctrl.pollNow();
      await Future<void>.delayed(Duration.zero);
      expect(
        (state['calls'] as List<String>)
            .where((c) => c == 'GET /api/eta')
            .length,
        1,
      );

      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(ctrl.isMoving, isFalse);
      expect(ctrl.currentInterval, const Duration(seconds: 10));
      expect((state['presencePayloads'] as List).length, 1);

      // 2) Live origin movement >= 8m (both via controller & LiveLocationController listener) switches to 4s & respects cooldown
      ctrl.updateOrigin(const LatLng(-6.3612, 106.8212));
      await ctrl.pollNow();
      expect(ctrl.isMoving, isTrue);
      expect(ctrl.currentInterval, const Duration(seconds: 4));
      expect((state['presencePayloads'] as List).length, 1);

      await liveLoc.setManualPoint(const LatLng(-6.3620, 106.8225));
      expect(ctrl.origin, const LatLng(-6.3620, 106.8225));

      // 3) Network error sets error banner without crashing & preserves polling schedule
      state['etaError'] = true;
      await ctrl.pollNow();
      expect(ctrl.error, isNotNull);
      expect(ctrl.isPolling, isTrue);

      // 4) Recover + simulation step triggers <= 25m arrival, clears timer, fires onArrived once
      state['etaError'] = false;
      await ctrl.advanceSimulationStep(totalSteps: 2);
      expect(ctrl.arrived, isTrue);
      expect(arrivedCount, 1);
      expect(ctrl.isPolling, isFalse);
      final payloads = state['presencePayloads'] as List<Map<String, dynamic>>;
      expect(payloads.last['location_source'], 'simulated');

      ctrl.dispose();
      liveLoc.dispose();
      await locSvc.closeStream();
      auth.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'OsmMap renders OSRM primary + alternative polylines & 25m zone across route selection',
    (tester) async {
      int selectedIdx = 0;
      final routeRes = RouteResult.fromJson({
        'source': 'osrm',
        'estimate_only': false,
        'arrived': false,
        'routes': [
          {
            'index': 0,
            'distance_m': 810.0,
            'eta_s': 110.0,
            'points': [
              [-6.360, 106.820],
              [-6.365, 106.827],
            ],
            'steps': [
              {
                'name': 'Jl. Margonda',
                'distance_m': 810,
                'eta_s': 110,
                'maneuver_type': 'depart',
                'modifier': '',
              },
            ],
          },
          {
            'index': 1,
            'distance_m': 950.0,
            'eta_s': 145.0,
            'points': [
              [-6.360, 106.820],
              [-6.362, 106.825],
              [-6.365, 106.827],
            ],
            'steps': [
              {
                'name': 'Jl. Kukusan',
                'distance_m': 950,
                'eta_s': 145,
                'maneuver_type': 'turn',
                'modifier': 'left',
              },
            ],
          },
        ],
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Stack(
                children: [
                  Positioned.fill(
                    child: OsmMap(
                      center: const LatLng(-6.363, 106.824),
                      marker: const LatLng(-6.365, 106.827),
                      routePoints: routeRes.routes[selectedIdx].points,
                      alternativeRoutes: [
                        routeRes.routes[selectedIdx == 0 ? 1 : 0].points,
                      ],
                      responderPoint: const LatLng(-6.360, 106.820),
                      responderLabel: 'Dummy Relawan',
                      arrivalRadiusM: 25.0,
                      onTileError: () {},
                    ),
                  ),
                  Positioned(
                    left: 16,
                    bottom: 16,
                    child: TextButton(
                      onPressed: () => setState(() => selectedIdx = 1),
                      child: Text('Rute ${selectedIdx + 1}: ${routeRes.routes[selectedIdx].steps.first.name}'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(PolylineLayer), findsOneWidget);
      expect(find.byType(CircleLayer), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Pin Responder Aktif: Dummy Relawan')),
        findsOneWidget,
      );
      expect(find.text('Dummy Relawan'), findsNothing);
      expect(find.textContaining('Rute 1'), findsOneWidget);

      await tester.tap(find.textContaining('Rute 1'));
      await tester.pump();
      expect(selectedIdx, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'Estimate-only routes render dotted polylines & honest labels across OsmMap, MapEtaDisplay, and ResponderTrackingBanner',
    (tester) async {
      final ctrl = ResponderTrackerController();
      ctrl.snapshot = ResponderLocationSnapshot.fromJson({
        'assigned': true,
        'online': true,
        'arrived': false,
        'responder_name': 'Relawan Est',
        'latitude': -6.360,
        'longitude': 106.820,
        'distance_m': 500,
        'eta_s': 600,
        'estimate_only': true,
        'route_source': 'straight_line_fallback',
        'location_source': 'simulated',
        'points': [[-6.360, 106.820], [-6.365, 106.827]],
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                OsmMap(
                  center: const LatLng(-6.363, 106.824),
                  routePoints: ctrl.routePoints,
                  routeIsEstimateOnly: true,
                  onTileError: () {},
                ),
                ResponderTrackingBanner(tracker: ctrl),
                const Positioned(
                  left: 12,
                  bottom: 12,
                  child: ColoredBox(
                    color: Color(0xFF0B1E3D),
                    child: MapEtaDisplay(etaS: 600, estimateOnly: true),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      final poly = tester.widget<PolylineLayer>(find.byType(PolylineLayer)).polylines.single;
      expect(poly.isDotted, isTrue);
      expect(poly.strokeWidth, 4.5);
      expect(find.byKey(const Key('map_eta_estimate_label')), findsOneWidget);
      expect(find.byKey(const Key('responder_banner_simulated_tag')), findsOneWidget);
      expect(find.byKey(const Key('responder_banner_estimate_tag')), findsOneWidget);

      ctrl.dispose();
    },
  );
}
