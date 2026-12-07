import 'dart:convert';

import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/alerts_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/coherence/pipeline_event_merger.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../Test_Support/flutter/fake_ws_channel.dart';

void main() {
  test(
    'Incident.fromMap & mergePipelineEvent track Laya/HITL stages without status regression',
    () {
      final parsed = Incident.fromMap({
        'id': 'INC-L5-1',
        'title': 'Sinyal Darurat SOS',
        'description': 'Kebakaran panel',
        'category': 'fire',
        'urgency': 'P1',
        'status': 'acknowledged',
        'approx_latitude': -6.362,
        'approx_longitude': 106.824,
        'needs_review': true,
        'cluster_id': 'CLS-05',
        'stage_timestamps': {'acknowledged': '2026-11-14T10:00:00Z'},
      });

      expect(parsed.latitude, -6.362);
      expect(parsed.longitude, 106.824);
      expect(parsed.needsReview, isTrue);
      expect(parsed.clusterId, 'CLS-05');
      expect(parsed.isPipelineConfirmedByBackend, isFalse);

      final afterBroadcast = mergePipelineEvent(parsed, {
        'type': 'incident.broadcast',
        'id': 'INC-L5-1',
        'status': 'broadcast',
        'stage_timestamps': {'broadcast': '2026-11-14T10:00:01Z'},
      });
      expect(afterBroadcast.status, 'broadcast');
      expect(afterBroadcast.isPipelineConfirmedByBackend, isTrue);

      final afterAi = mergePipelineEvent(afterBroadcast, {
        'type': 'incident.ai_updated',
        'id': 'INC-L5-1',
        'status': 'triaged',
        'stage_timestamps': {'triaged': '2026-11-14T10:00:03Z'},
      });
      // Monotonic rank keeps "broadcast" >= "triaged" while preserving triaged timestamp.
      expect(afterAi.status, 'broadcast');
      expect(afterAi.stageTimestamps['triaged'], '2026-11-14T10:00:03Z');

      final afterAccept = mergePipelineEvent(afterAi, {
        'type': 'incident.assignment_accepted',
        'id': 'INC-L5-1',
        'status': 'accepted',
        'stage_timestamps': {'accepted': '2026-11-14T10:00:10Z'},
      });
      expect(afterAccept.status, 'accepted');

      final lateAiFrame = mergePipelineEvent(afterAccept, {
        'type': 'incident.ai_updated',
        'id': 'INC-L5-1',
        'status': 'triaged',
        'stage_timestamps': {'triaged': '2026-11-14T10:00:12Z'},
      });
      expect(lateAiFrame.status, 'accepted');
      expect(lateAiFrame.stageTimestamps['triaged'], '2026-11-14T10:00:12Z');
    },
  );

  test(
    'ReporterCoherenceController reacts to live Laya AI, offer, accept & resolve WS frames',
    () async {
      final wsChannel = FakeWebSocketChannel();
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/api/incidents/INC-COH-5/pipeline') {
          return http.Response(
            jsonEncode({
              'current_status': 'resolved',
              'stage_timestamps': {
                'acknowledged': '2026-11-14T10:00:00Z',
                'triaged': '2026-11-14T10:00:02Z',
                'resolved': '2026-11-14T10:05:00Z',
              },
              'stages': [],
            }),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: mockHttp);
      final auth = AuthSessionService(api: api, inMemoryOnly: true);
      final location = LiveLocationController(
        locationService: LocationService(),
        api: api,
        authSession: auth,
        enablePositionStream: false,
      );
      final socket = CoordinationSocket(
        url: 'ws://127.0.0.1:8000/ws/alerts',
        channelFactory: (_) => wsChannel,
      );
      final coherence = ReporterCoherenceController(
        api: api,
        authSession: auth,
        liveLocation: location,
        socket: socket,
      );

      socket.connect(authToken: 'rep-token-5');
      coherence.recordLocalIncident(
        Incident(
          id: 'INC-COH-5',
          title: 'Sinyal Darurat SOS',
          description: 'Koridor berisiko',
          category: 'sos',
          urgency: 'P1',
          status: 'acknowledged',
          latitude: -6.362,
          longitude: 106.824,
          createdAt: DateTime.utc(2026, 11, 14, 10),
        ),
      );

      wsChannel.incoming.add(
        jsonEncode({
          'type': 'incident.broadcast',
          'id': 'INC-COH-5',
          'status': 'broadcast',
          'stage_timestamps': {'broadcast': '2026-11-14T10:00:01Z'},
        }),
      );
      wsChannel.incoming.add(
        jsonEncode({
          'type': 'incident.ai_updated',
          'id': 'INC-COH-5',
          'status': 'triaged',
          'triage_status': 'completed',
          'stage_timestamps': {'triaged': '2026-11-14T10:00:02Z'},
        }),
      );
      wsChannel.incoming.add(
        jsonEncode({
          'type': 'incident.offered',
          'id': 'INC-COH-5',
          'status': 'offered',
          'stage_timestamps': {'offered': '2026-11-14T10:00:05Z'},
        }),
      );
      wsChannel.incoming.add(
        jsonEncode({
          'type': 'incident.resolved',
          'id': 'INC-COH-5',
          'status': 'resolved',
          'stage_timestamps': {'resolved': '2026-11-14T10:05:00Z'},
        }),
      );

      await Future<void>.delayed(const Duration(milliseconds: 20));
      final current = coherence.recentIncidents.firstWhere(
        (e) => e.id == 'INC-COH-5',
      );
      expect(current.status, 'resolved');
      expect(current.stageTimestamps.containsKey('triaged'), isTrue);
      expect(current.stageTimestamps.containsKey('offered'), isTrue);
      expect(current.stageTimestamps.containsKey('resolved'), isTrue);

      coherence.dispose();
      socket.dispose();
      location.dispose();
      auth.dispose();
      api.dispose();
      await wsChannel.incoming.close();
    },
  );

  testWidgets(
    'AlertsScreen refreshes cleanly when incident.ai_updated & incident.resolved arrive via WS',
    (tester) async {
      final wsChannel = FakeWebSocketChannel();
      var fetchCalls = 0;
      var serverRows = <Map<String, dynamic>>[
        {
          'id': 'INC-ALT-1',
          'title': 'Asap di Lab Kimia',
          'description': 'Triage berjalan',
          'category': 'fire',
          'urgency': 'P1',
          'status': 'broadcast',
          'latitude': -6.362,
          'longitude': 106.824,
          'needs_review': true,
          'created_at': '2026-11-14T10:00:00Z',
        },
      ];

      final mockHttp = MockClient((request) async {
        if (request.url.path == '/api/incidents') {
          fetchCalls += 1;
          return http.Response(jsonEncode(serverRows), 200);
        }
        return http.Response('[]', 200);
      });

      final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: mockHttp);
      final auth = AuthSessionService(api: api, inMemoryOnly: true);
      final socket = CoordinationSocket(
        url: 'ws://127.0.0.1:8000/ws/alerts',
        channelFactory: (_) => wsChannel,
      );
      socket.connect(authToken: 'rep-alt-1');

      await tester.pumpWidget(
        MaterialApp(
          home: AlertsScreen(api: api, socket: socket, authSession: auth),
        ),
      );
      await tester.pumpAndSettle();
      expect(fetchCalls, 1);
      expect(find.text('Asap di Lab Kimia'), findsOneWidget);

      serverRows = [
        {
          ...serverRows.first,
          'status': 'resolved',
          'needs_review': false,
          'title': 'Asap di Lab Kimia (Tuntas)',
        },
      ];
      wsChannel.incoming.add(
        jsonEncode({
          'type': 'incident.corrected',
          'id': 'INC-ALT-1',
          'triage_status': 'reviewed',
        }),
      );
      await tester.pumpAndSettle();
      expect(fetchCalls, greaterThanOrEqualTo(2));
      expect(find.text('Asap di Lab Kimia (Tuntas)'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      socket.dispose();
      auth.dispose();
      api.dispose();
      await wsChannel.incoming.close();
    },
  );
}
