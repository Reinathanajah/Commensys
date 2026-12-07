import 'dart:convert';

import 'package:commencys/screens/alerts_screen.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/services/offline/offline_queue_storage.dart';
import 'package:commencys/services/offline/offline_submission_queue.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import '../../../Test_Support/flutter/fake_ws_channel.dart';
import '../helpers/reporter_fakes.dart';

void main() {
  testWidgets(
    'E2E Vertical Slice: Offline SOS -> queued_offline -> WS reconnect auto-flush -> monotonic WS status convergence',
    (tester) async {
      final channels = <FakeWebSocketChannel>[];
      final state = <String, dynamic>{'offline': true};
      final api = buildIntegrate02Api(state);
      final auth = AuthSessionService(api: api, inMemoryOnly: true)
        ..sessionNotifier.value = AuthSession.fromApiPayload({
          'access_token': 'jwt.e2e.02',
          'user': {
            'id': 'usr_wahibjosh',
            'username': 'wahibjosh',
            'display_name': 'Wahib',
            'role': 'reporter',
          },
        });
      final loc = LiveLocationController(
        locationService: LocationService(),
        api: api,
        authSession: auth,
        enablePositionStream: false,
      );
      await loc.setManualPoint(
        const LatLng(-6.3654, 106.8315),
        locationName: 'FT UI Depok',
      );

      final queue = OfflineSubmissionQueue(
        api: api,
        store: MemoryOfflineQueueStore(),
      );
      final socket = CoordinationSocket(
        url: 'ws://127.0.0.1:8000/ws/alerts',
        heartbeatInterval: const Duration(seconds: 30),
        channelFactory: (_) {
          final ch = FakeWebSocketChannel();
          channels.add(ch);
          return ch;
        },
      );
      final coherence = ReporterCoherenceController(
        api: api,
        authSession: auth,
        liveLocation: loc,
        socket: socket,
        offlineQueue: queue,
      );

      // 1. Offline SOS dispatch queues cleanly with stable Idempotency-Key & optimistic queued_offline entry
      final queuedIncident = await coherence.dispatchSos(
        idempotencyKey: 'e2e-idem-sos-02',
        category: 'Kebakaran',
        description: 'Gedung rektorat lantai 1',
      );
      expect(queuedIncident.status, 'queued_offline');
      expect(queue.pendingCount, 1);
      expect(coherence.recentIncidents.single.status, 'queued_offline');

      // Render AlertsScreen -> purged pending banner stays absent, offline placeholder card stays visible
      await tester.pumpWidget(
        MaterialApp(
          home: AlertsScreen(
            api: api,
            socket: socket,
            coherence: coherence,
            authSession: auth,
            offlineQueue: queue,
          ),
        ),
      );
      await tester.pump();
      expect(
        find.textContaining('menunggu koneksi untuk dikirim'),
        findsNothing,
      );
      expect(find.text('Kirim Sekarang'), findsNothing);
      expect(find.text('Menunggu jaringan'), findsOneWidget);

      // 2. Network returns & WS reconnects -> WsSyncBridge auto-flushes queue with SAME Idempotency-Key
      state['offline'] = false;
      socket.connect();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(queue.pendingCount, 0);
      expect(state['idemKeys'], contains('e2e-idem-sos-02'));
      final syncedId = (state['incidents'] as List).first['id'] as String;
      expect(
        coherence.recentIncidents.any(
          (i) => i.id == syncedId && i.status == 'acknowledged',
        ),
        isTrue,
      );

      // 3. Monotonic pipeline progression via WS events + anti-downgrade guard
      channels.first.incoming.add(
        jsonEncode({
          'type': 'incident.assignment_accepted',
          'id': syncedId,
          'status': 'accepted',
        }),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        coherence.recentIncidents.firstWhere((i) => i.id == syncedId).status,
        'accepted',
      );

      // Late out-of-order downgrade 'broadcast' must NEVER regress 'accepted' back to 'broadcast'
      coherence.applyPipelineEvent({'id': syncedId, 'status': 'broadcast'});
      expect(
        coherence.recentIncidents.firstWhere((i) => i.id == syncedId).status,
        'accepted',
      );

      coherence.dispose();
      queue.dispose();
      socket.dispose();
      loc.dispose();
      auth.dispose();
      api.dispose();
    },
  );
}
