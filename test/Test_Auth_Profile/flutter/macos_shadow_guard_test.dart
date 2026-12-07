import 'dart:convert';

import 'package:commencys/screens/auth_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/location/responder_tracker_controller.dart';
import 'package:commencys/services/notifications/home_widget_platform_bridge.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets(
    'macOS shadow test: platform bridge no-ops cleanly, AuthScreen renders without overflow, and responder tracker emits zero mid-dot OS alerts',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        HomeWidgetPlatformBridge.debugResponderNotificationSink = null;
      });

      await HomeWidgetPlatformBridge.syncUnreadDot(true);
      await HomeWidgetPlatformBridge.showEnvelopeNotification(body: 'Mac shadow envelope');
      await HomeWidgetPlatformBridge.showResponderStatusNotification(body: 'Ahmad Relawan menuju lokasi');
      await HomeWidgetPlatformBridge.cancelEnvelopeNotification();
      expect(await HomeWidgetPlatformBridge.consumeInitialPopup(), isNull);
      void noopHandler(String _) {}
      HomeWidgetPlatformBridge.attachPopupHandler(noopHandler);
      HomeWidgetPlatformBridge.detachPopupHandler(noopHandler);

      var arrived = false;
      final client = MockClient((req) async {
        if (req.url.path == '/api/incidents/inc-mac-1/responder-location') {
          return http.Response(
            jsonEncode({
              'incident_id': 'inc-mac-1',
              'assigned': true,
              'online': true,
              'responder_name': 'Ahmad Relawan',
              'latitude': -6.365,
              'longitude': 106.827,
              'distance_m': arrived ? 8 : 340,
              'eta_s': arrived ? 0 : 120,
              'arrived': arrived,
              'points': [
                [-6.365, 106.827],
                [-6.3651, 106.8271],
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });
      final api = ApiClient(baseUrl: 'https://api.commensys.my.id', client: client);
      final auth = AuthSessionService(api: api, inMemoryOnly: true);
      auth.sessionNotifier.value = const AuthSession(
        userId: 'usr_mac_shadow',
        username: 'mac_shadow',
        displayName: 'Mac Shadow',
        role: 'reporter',
        roleOrDefault: 'reporter',
        verified: true,
        accessToken: 'tok-mac',
      );

      final osAlerts = <String>[];
      HomeWidgetPlatformBridge.debugResponderNotificationSink = (_, body) async {
        osAlerts.add(body);
      };
      final tracker = ResponderTrackerController(api: api, authSession: auth);
      tracker.start('inc-mac-1');
      await tester.pump(const Duration(milliseconds: 40));
      expect(osAlerts, contains('Ahmad Relawan menuju lokasi'));
      expect(osAlerts.every((m) => !m.contains('\u00B7')), isTrue);

      arrived = true;
      await tracker.pollNow();
      expect(osAlerts, contains('Ahmad Relawan sudah tiba di lokasi'));
      expect(tracker.isTracking, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          home: AuthScreen(
            onAuthenticated: () {},
            authSession: auth,
            initialStep: AuthStep.signIn,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(AuthScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      tracker.dispose();
      auth.dispose();
      api.dispose();
      debugDefaultTargetPlatformOverride = null;
    },
  );
}
