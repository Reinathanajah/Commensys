import 'package:commencys/screens/map_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location/responder_tracker_controller.dart';
import 'package:commencys/services/location/navigation_polling_controller.dart';
import 'package:commencys/services/notifications/home_widget_platform_bridge.dart';
import 'package:commencys/widgets/map/responder_tracking_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'helpers/navigation_fakes.dart';

void main() {
  testWidgets(
      'E2E Two-Account Vertical Slice: Dummy Volunteer OSRM preview -> accept -> step to <=25m -> Reporter MapScreen live tracking',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 1280);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final state = <String, dynamic>{'arriveOnEtaStep': 2, 'responderName': 'Dummy Relawan Live'};
    final api = buildIntegrate04Api(state);
    final adminAuth = makeInt04Session(api, userId: 'usr_adm_test01', role: 'admin', name: 'The-Chosen-One');
    await api.createDummyUser(
      authorizationHeader: adminAuth.currentSession!.authorizationHeader,
      username: 'dummy_e2e_04',
      password: 'pass',
      displayName: 'Dummy Relawan Live',
    );
    final dummyVolAuth = makeInt04Session(api, userId: 'usr_dummy_1', role: 'volunteer', name: 'Dummy Relawan Live');
    final repAuth = makeInt04Session(api, userId: 'usr_wahibjosh', role: 'reporter', name: 'Wahib Josh');
    final locSvc = FakeInt04LocationService();
    final volLive = LiveLocationController(locationService: locSvc, api: api, authSession: dummyVolAuth, enablePositionStream: false);
    await volLive.acquireInitialPosition();

    final navCtrl = NavigationPollingController(
      api: api,
      authSession: dummyVolAuth,
      liveLocation: volLive,
    );

    // Phase 1: Volunteer inspects OSRM route-preview, accepts -> active /api/eta polling -> arrives <=25m
    navCtrl.start(
      incidentId: 'inc-04',
      destination: const LatLng(-6.365, 106.827),
      accepted: false,
    );
    await tester.pump(const Duration(milliseconds: 30));
    expect(state['calls'], contains('GET /api/volunteer/tasks/inc-04/route-preview'));
    expect(navCtrl.routeResult?.routes.length, greaterThanOrEqualTo(2));

    navCtrl.start(
      incidentId: 'inc-04',
      destination: const LatLng(-6.365, 106.827),
      accepted: true,
    );
    await tester.pump(const Duration(milliseconds: 30));
    expect(state['calls'], contains('GET /api/eta'));

    await navCtrl.advanceSimulationStep(totalSteps: 2);
    expect(navCtrl.arrived, isTrue);
    volLive.dispose();

    // Phase 2: Other-End Reporter MapScreen tracks live dummy volunteer approaching & arriving <= 25m via Out-of-App OS notifications
    final osNotifs = <({String title, String body})>[];
    HomeWidgetPlatformBridge.debugResponderNotificationSink = (title, body) async {
      osNotifs.add((title: title, body: body));
    };
    addTearDown(() => HomeWidgetPlatformBridge.debugResponderNotificationSink = null);

    final tracker = ResponderTrackerController(api: api, authSession: repAuth);
    tracker.start('inc-04');

    await tester.pumpWidget(
      MaterialApp(
        home: MapScreen(location: locSvc, responderTracker: tracker),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));

    expect(find.byType(ResponderTrackingBanner), findsNothing);
    expect(osNotifs.any((n) => n.body == 'Dummy Relawan Live menuju lokasi'), isTrue);
    expect(find.byType(PolylineLayer), findsOneWidget);

    state['trackerArrived'] = true;
    await tracker.pollNow();
    await tester.pump();
    expect(find.byType(ResponderTrackingBanner), findsNothing);
    expect(osNotifs.any((n) => n.body == 'Dummy Relawan Live sudah tiba di lokasi'), isTrue);
    expect(tracker.isTracking, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    navCtrl.dispose();
    tracker.dispose();
    await locSvc.closeStream();
    adminAuth.dispose();
    dummyVolAuth.dispose();
    repAuth.dispose();
    api.dispose();
  });
}
