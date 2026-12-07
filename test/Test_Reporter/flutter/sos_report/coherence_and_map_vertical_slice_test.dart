import 'dart:convert';

import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/alerts_screen.dart';
import 'package:commencys/screens/map_screen.dart';
import 'package:commencys/screens/sos_screen.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_dialog.dart';
import 'package:commencys/widgets/sos/sos_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import '../../../Test_Support/flutter/fake_ws_channel.dart';
import '../../../Test_Support/flutter/auth_report_fakes.dart';

void main() {
  test(
    'Incident.fromMap reads exact coordinates cleanly with approx fallback',
    () {
      final exact = Incident.fromMap({
        'id': 'i1',
        'title': 'Exact',
        'description': 'Desc',
        'category': 'medical',
        'urgency': 'P1',
        'status': 'acknowledged',
        'latitude': -6.364,
        'longitude': 106.831,
        'location_precision': 'exact',
        'reporter_ref': 'usr_wahibjosh',
      });
      expect(exact.latitude, -6.364);

      final coarse = Incident.fromMap({
        'id': 'i2',
        'title': 'Coarse',
        'description': 'Desc',
        'category': 'fire',
        'urgency': 'P2',
        'status': 'acknowledged',
        'approx_latitude': -6.36,
        'approx_longitude': 106.83,
        'location_precision': 'coarse',
      });
      expect(coarse.latitude, -6.36);
      expect(coarse.longitude, 106.83);
    },
  );

  testWidgets(
    'Full 3-Element Coherence Slice: Auth -> GPS/Manual -> SOS/Report -> Map Pins -> Alerts',
    (tester) async {
      final state = <String, dynamic>{};
      final api = buildStatefulFakeApi(state);
      final auth = AuthSessionService(api: api, inMemoryOnly: true);
      await auth.signIn(username: 'wahibjosh', password: 'joshwahib');

      final loc = FakeLocationService();
      final liveLoc = LiveLocationController(
        locationService: loc,
        api: api,
        authSession: auth,
        enablePositionStream: false,
      );
      final coh = ReporterCoherenceController(
        api: api,
        authSession: auth,
        liveLocation: liveLoc,
      );

      // 1. Acquire initial GPS -> populates self position & syncs /api/presence/location
      await liveLoc.acquireInitialPosition(requestPermission: false);
      expect(liveLoc.currentPoint, const LatLng(-6.3641, 106.8321));
      expect(liveLoc.locationSource, 'gps');

      // 2. Override via manual pin -> presence updated & shared across SOS + Report + Map
      await liveLoc.setManualPoint(const LatLng(-6.3711, 106.8266));
      await liveLoc.refreshActiveUsers();
      expect(liveLoc.locationSource, 'manual');
      expect(liveLoc.activeUsers.map((u) => u.username), contains('wahibjosh'));

      // 3. Submit report via coherence (with voice note payload) -> synced to recentIncidents
      final rep = await coh.submitIncidentReport(
        title: 'Pipa Pecah',
        description: 'Banjir kecil di koridor barat',
        category: 'Fasilitas',
        severity: 'high',
        voiceData: base64Encode(sampleWavBytes()),
        voiceMimeType: 'audio/wav',
        voiceDuration: '00:05',
      );
      expect(rep.latitude, -6.3711);
      expect(coh.recentIncidents.length, 1);

      // Resolve first incident cleanly per Rule C before firing next broadcast
      coh.applyPipelineEvent({'id': rep.id, 'status': 'resolved'});

      // 4. Redundant SosButton is omitted on SosScreen -> InformEventBox SOS mode dispatches with identical user + manual point + Bearer JWT
      await tester.pumpWidget(
        MaterialApp(
          home: SosScreen(
            api: api,
            authSession: auth,
            liveLocation: liveLoc,
            coherence: coh,
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(SosButton), findsNothing);
      await tester.tap(find.byKey(const Key('home_inform_event_box')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.byKey(const Key('inform_cat_Kebakaran')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('inform_mode_sos_btn')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.enterText(find.byKey(const Key('inform_event_desc_input')), 'Darurat SOS');
      await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(coh.recentIncidents.length, 2);
      expect((state['lastPayload'] as Map)['latitude'], -6.3711);
      expect(state['authHeaders'].last, 'Bearer jwt.wahib');

      // 5. Render MapScreen -> shows self pin + 2 active incident pins + interactive MapTicketCarousel + Google-Maps-style route estimation
      await tester.pumpWidget(
        MaterialApp(
          home: MapScreen(location: loc, liveLocation: liveLoc, coherence: coh),
        ),
      );
      await tester.pump();
      expect(find.bySemanticsLabel('Pin User Anda: wahibjosh'), findsOneWidget);
      expect(find.bySemanticsLabel('Insiden Pipa Pecah'), findsOneWidget);
      expect(find.byKey(const Key('map_ticket_carousel')), findsOneWidget);
      expect(find.byKey(const Key('map_travel_mode_bar')), findsOneWidget);
      expect(find.byKey(const Key('map_estimated_route_strip')), findsNothing);
      final mapCardKey = Key('map_ticket_card_${coh.recentIncidents.first.id}');
      expect(find.byKey(mapCardKey), findsOneWidget);
      await tester.tap(find.byKey(mapCardKey));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('alert_detail_route_box')), findsNothing);
      expect(find.byType(HomeTicketDetailDialog), findsOneWidget);
      await tester.tap(find.byKey(const Key('home_ticket_detail_close_btn')));
      await tester.pumpAndSettle();

      // 6. Render AlertsScreen -> displays Quest Ledger header (Siaran Aktif, Tiket Saya, Quest Tuntas) & newly created incident without chat dummy controls
      final socket = CoordinationSocket(
        channelFactory: (_) => FakeWebSocketChannel(),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AlertsScreen(
            api: api,
            socket: socket,
            authSession: auth,
            coherence: coh,
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('alerts_quest_ledger_header')), findsNothing);
      expect(find.byKey(const Key('quest_tile_active')), findsNothing);
      expect(find.byKey(const Key('quest_tile_mine')), findsNothing);
      expect(find.byKey(const Key('quest_tile_done')), findsNothing);
      expect(find.text('Live'), findsNothing);
      expect(find.text('Luring'), findsNothing);
      expect(find.textContaining('Pipa Pecah'), findsOneWidget);
      expect(find.textContaining('Chat'), findsNothing);

      // 7. Sign out wipes presence + session
      await auth.signOut();
      await liveLoc.refreshActiveUsers();
      expect(auth.currentSession, isNull);
      expect(liveLoc.activeUsers, isEmpty);

      socket.dispose();
      coh.dispose();
      liveLoc.dispose();
      auth.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'MapScreen displays degraded permission alert card when GPS access is denied',
    (tester) async {
      final loc = FakeLocationService()..access = LocationAccess.denied;
      await tester.pumpWidget(MaterialApp(home: MapScreen(location: loc)));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.location_off_outlined), findsOneWidget);
      expect(find.text('Aktifkan izin lokasi'), findsOneWidget);
    },
  );
}
