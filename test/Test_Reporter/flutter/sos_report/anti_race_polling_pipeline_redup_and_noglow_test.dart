import 'dart:async';
import 'dart:convert';

import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/alerts/alerts_data_helper.dart';
import 'package:commencys/screens/map/routing/participant_route_coordinator.dart';
import 'package:commencys/screens/sos/sos_screen_controller.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/coherence/pipeline_event_merger.dart';
import 'package:commencys/services/coherence/pipeline_refresh_helper.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/services/osrm/route_prefetch_cache.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/pipeline/need_our_help_summary_card.dart';
import 'package:commencys/widgets/pipeline/pipeline_redup_banner.dart';
import 'package:commencys/widgets/pipeline/pipeline_stepper.dart';
import 'package:commencys/widgets/sos/overlays/sos_countdown_overlay.dart';
import 'package:commencys/widgets/sos/sos_button.dart';
import 'package:commencys/widgets/sos/overlays/sos_countdown_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

import '../../../Test_Support/flutter/fake_ws_channel.dart';

class _FixedReadyLocationService extends LocationService {
  @override
  Future<LocationAccess> checkAccess() async => LocationAccess.ready;

  @override
  Future<Position> currentPosition() async {
    return Position(
      longitude: 106.831,
      latitude: -6.365,
      timestamp: DateTime(2026, 11, 14, 12, 0),
      accuracy: 8.0,
      altitude: 0.0,
      altitudeAccuracy: 0.0,
      heading: 0.0,
      headingAccuracy: 0.0,
      speed: 0.0,
      speedAccuracy: 0.0,
    );
  }
}

void _assertNoGlow(WidgetTester tester) {
  for (final container in tester.widgetList<Container>(
    find.byType(Container),
  )) {
    final dec = container.decoration;
    if (dec is BoxDecoration && dec.boxShadow != null) {
      for (final shadow in dec.boxShadow!) {
        expect(shadow.blurRadius, lessThanOrEqualTo(12.0));
        expect(shadow.spreadRadius, lessThanOrEqualTo(0.0));
      }
    }
  }
  for (final text in tester.widgetList<Text>(find.byType(Text))) {
    final shadows = text.style?.shadows;
    if (shadows != null) {
      for (final s in shadows) {
        expect(s.blurRadius, lessThanOrEqualTo(12.0));
      }
    }
  }
}

void main() {
  group('INT10 Anti-Race Polling & In-Flight Lock Slices', () {
    test(
      'LiveLocationController enforces in-flight lock, cooldown only on 2xx & manual camera lock',
      () async {
        final firstSyncCompleter = Completer<http.Response>();
        var presenceUpdateCalls = 0;
        var failNextUpdate = false;

        final client = MockClient((req) async {
          if (req.url.path == '/api/presence/location') {
            presenceUpdateCalls += 1;
            if (presenceUpdateCalls == 1) return firstSyncCompleter.future;
            if (failNextUpdate) {
              return http.Response('{"detail":"temporary 503"}', 503);
            }
            return http.Response(jsonEncode({'status': 'ok'}), 200);
          }
          if (req.url.path == '/api/presence/users') {
            return http.Response(jsonEncode([]), 200);
          }
          return http.Response('{}', 200);
        });

        final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: client);
        addTearDown(api.dispose);
        final auth = AuthSessionService(api: api, inMemoryOnly: true)
          ..sessionNotifier.value = const AuthSession(
            accessToken: 'tok-josh',
            userId: 'usr_wahibjosh',
            username: 'wahibjosh',
            displayName: 'Wahib Josh',
            role: 'reporter',
            roleOrDefault: 'reporter',
            verified: true,
          );
        addTearDown(auth.dispose);

        final ctrl = LiveLocationController(
          locationService: _FixedReadyLocationService(),
          api: api,
          authSession: auth,
          enablePositionStream: false,
        );
        addTearDown(ctrl.dispose);

        // Set valid manual point; in-flight lock prevents second concurrent HTTP call
        final firstPush = ctrl.setManualPoint(
          const LatLng(-6.3651, 106.8312),
          locationName: 'FTUI',
        );
        await Future<void>.delayed(Duration.zero);
        expect(ctrl.isSyncingPresence, isTrue);
        await ctrl.syncPresenceNow(force: true);
        expect(presenceUpdateCalls, 1);

        firstSyncCompleter.complete(
          http.Response(jsonEncode({'status': 'ok'}), 200),
        );
        await firstPush;
        expect(ctrl.isSyncingPresence, isFalse);

        // Non-forced sync inside cooldown after 2xx success is skipped
        await ctrl.syncPresenceNow(force: false);
        expect(presenceUpdateCalls, 1);

        // Non-finite coordinate rejection
        await ctrl.setManualPoint(const LatLng(double.nan, 106.8));
        expect(ctrl.currentPoint?.latitude, -6.3651);
        expect(ctrl.locationSource, 'manual');

        // Manual pin sets hasUserMovedMap=true; recenter clears it & markUserMovedMap re-locks it
        expect(ctrl.hasUserMovedMap, isTrue);
        ctrl.recenterCameraFollow();
        expect(ctrl.hasUserMovedMap, isFalse);
        ctrl.markUserMovedMap();
        expect(ctrl.hasUserMovedMap, isTrue);
        ctrl.recenterCameraFollow();
        expect(ctrl.hasUserMovedMap, isFalse);

        // Failure on presence update must NOT block subsequent forced retry
        failNextUpdate = true;
        await ctrl.syncPresenceNow(force: true);
        expect(presenceUpdateCalls, 2);
        failNextUpdate = false;
        await ctrl.syncPresenceNow(force: true);
        expect(presenceUpdateCalls, 3);
      },
    );
  });

  group('INT10 Pipeline Merge, Refresh Helper & ReporterCoherenceController', () {
    test(
      'mergePipelineEvent advances monotonically and syncActiveIncidentsPipeline skips resolved/offline',
      () async {
        final requestedPipelineIds = <String>[];
        final client = MockClient((req) async {
          if (req.url.path.endsWith('/pipeline')) {
            final id = req.url.pathSegments[2];
            requestedPipelineIds.add(id);
            return http.Response(
              jsonEncode({
                'incident_id': id,
                'current_status': 'accepted',
                'active_stage': 'accepted',
                'is_accepted': true,
                'is_terminal': false,
                'stage_timestamps': {
                  'acknowledged': '2026-11-14T10:00:00Z',
                  'triaged': '2026-11-14T10:00:01Z',
                  'broadcast': '2026-11-14T10:00:02Z',
                  'accepted': '2026-11-14T10:00:05Z',
                },
                'stages': const [],
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        });

        final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: client);
        addTearDown(api.dispose);
        final auth = AuthSessionService(api: api, inMemoryOnly: true)
          ..sessionNotifier.value = const AuthSession(
            accessToken: 'tok-josh',
            userId: 'usr_wahibjosh',
            username: 'wahibjosh',
            displayName: 'Wahib Josh',
            role: 'reporter',
            roleOrDefault: 'reporter',
            verified: true,
          );
        addTearDown(auth.dispose);

        final loc = LiveLocationController(
          locationService: _FixedReadyLocationService(),
          api: api,
          authSession: auth,
          enablePositionStream: false,
        );
        addTearDown(loc.dispose);

        final coherence = ReporterCoherenceController(
          api: api,
          authSession: auth,
          liveLocation: loc,
        );
        addTearDown(coherence.dispose);

        final active = Incident(
          id: 'INC-ACTIVE',
          title: 'SOS',
          description: 'Darurat',
          category: 'SOS',
          urgency: 'P1',
          status: 'acknowledged',
          latitude: -6.365,
          longitude: 106.831,
          createdAt: DateTime(2026, 11, 14, 10, 0),
          stageTimestamps: const {'acknowledged': '2026-11-14T10:00:00Z'},
        );
        final queued = active.copyWith(
          id: 'INC-OFFLINE',
          status: 'queued_offline',
        );
        final done = active.copyWith(id: 'INC-DONE', status: 'resolved');

        coherence.recordLocalIncident(active);
        coherence.recordLocalIncident(queued);
        coherence.recordLocalIncident(done);

        // Sync only active (neither resolved nor queued_offline)
        await syncActiveIncidentsPipeline(
          api: api,
          authSession: auth,
          incidents: coherence.recentIncidents,
          isDisposed: () => false,
          onApplyEvent: coherence.applyPipelineEvent,
        );
        expect(requestedPipelineIds, ['INC-ACTIVE']);

        final synced = coherence.recentIncidents.firstWhere(
          (i) => i.id == 'INC-ACTIVE',
        );
        expect(synced.status, 'accepted');
        expect(synced.isPipelineConfirmedByBackend, isTrue);

        // Regressive stale event after accepted must NOT downgrade status
        final regressed = mergePipelineEvent(synced, {
          'id': 'INC-ACTIVE',
          'type': 'incident.broadcast',
          'status': 'acknowledged',
        });
        expect(regressed.status, 'accepted');

        // Explicit rejection transitions backwards cleanly when requested
        final rejected = mergePipelineEvent(synced, {
          'id': 'INC-ACTIVE',
          'type': 'incident.assignment_rejected',
          'status': 'broadcast',
        });
        expect(rejected.status, 'broadcast');
      },
    );
  });

  group('INT10 Redup-State, NeedOurHelpSummaryCard & No-Glow Policy', () {
    testWidgets(
      'NeedOurHelpSummaryCard transitions redup banner & stepper cleanly with No-Glow',
      (tester) async {
        var mapTaps = 0;
        var newReportTaps = 0;

        final ackInc = Incident(
          id: 'INC-900',
          title: 'Bantuan Medis',
          description: 'Pingsan di aula',
          category: 'Medis',
          urgency: 'P1',
          status: 'acknowledged',
          latitude: -6.365,
          longitude: 106.831,
          createdAt: DateTime(2026, 11, 14, 11, 0),
          photoPath: '/tmp/evidence.png',
          photoMimeType: 'image/png',
          isVoiceNote: true,
          voiceDuration: '00:08',
          stageTimestamps: const {'acknowledged': '2026-11-14T04:00:00Z'},
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    NeedOurHelpSummaryCard(
                      incident: ackInc,
                      onFocusMap: () => mapTaps += 1,
                      onNewReport: () => newReportTaps += 1,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        expect(
          find.byKey(const Key('need_our_help_summary_card')),
          findsOneWidget,
        );
        expect(find.byType(PipelineRedupBanner), findsOneWidget);
        expect(
          find.textContaining('mode redup sementara aktif'),
          findsOneWidget,
        );
        expect(find.text('Foto + Suara'), findsOneWidget);
        expect(find.byType(PipelineStepper), findsOneWidget);
        expect(find.text('Ditawarkan'), findsOneWidget);
        _assertNoGlow(tester);

        // Tap summary action callbacks
        await tester.tap(find.text('Lihat Peta'));
        await tester.tap(find.text('Laporan Baru'));
        await tester.pump();
        expect(mapTaps, 1);
        expect(newReportTaps, 1);

        // Update to offered (2 relawan) then accepted (2 relawan) -> multi-volunteer summary & offered confirmed
        final offeredInc = ackInc.copyWith(
          status: 'offered',
          offeredVolunteers: const ['vol-1', 'vol-2'],
          stageTimestamps: const {
            'acknowledged': '2026-11-14T04:00:00Z',
            'offered': '2026-11-14T04:00:03Z',
          },
        );
        expect(offeredInc.isPipelineConfirmedByBackend, isTrue);

        // Update to resolved -> redup banner flips to confirmed real-time
        final resolvedInc = ackInc.copyWith(
          status: 'resolved',
          acceptedVolunteers: const ['vol-1', 'vol-2'],
          stageTimestamps: const {
            'acknowledged': '2026-11-14T04:00:00Z',
            'triaged': '2026-11-14T04:00:01Z',
            'broadcast': '2026-11-14T04:00:02Z',
            'offered': '2026-11-14T04:00:03Z',
            'accepted': '2026-11-14T04:00:05Z',
            'resolved': '2026-11-14T04:01:00Z',
          },
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    NeedOurHelpSummaryCard(incident: resolvedInc),
                  ],
                ),
              ),
            ),
          ),
        );
        expect(find.textContaining('peta tetap jernih'), findsOneWidget);
        expect(find.text('2 Relawan Aktif'), findsOneWidget);
        _assertNoGlow(tester);
      },
    );

    testWidgets(
      'SosCountdownOverlay, SosCountdownDialog & SosButton obey No-Glow and abort cleanly',
      (tester) async {
        var aborted = false;
        var canceledDialog = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SosCountdownOverlay(
                countdownSeconds: 3,
                onAbort: () => aborted = true,
              ),
            ),
          ),
        );
        expect(find.text('3'), findsOneWidget);
        expect(find.text('BATALKAN SOS'), findsOneWidget);
        _assertNoGlow(tester);
        await tester.tap(find.text('BATALKAN SOS'));
        await tester.pump();
        expect(aborted, isTrue);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  SosCountdownDialog(
                    onConfirmed: () {},
                    onCanceled: () => canceledDialog = true,
                  ),
                  SosButton(onTrigger: () {}),
                ],
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 120));
        _assertNoGlow(tester);
        await tester.tap(find.text('Cancel'));
        await tester.pump();
        expect(canceledDialog, isTrue);

        // INT10-PART-B: Backgrounding app (AppLifecycleState.paused) cancels active SosCountdownDialog safely
        var pausedCanceled = false;
        var pausedConfirmed = false;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SosCountdownDialog(
                onConfirmed: () => pausedConfirmed = true,
                onCanceled: () => pausedCanceled = true,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump(const Duration(seconds: 4));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        expect(pausedCanceled, isTrue);
        expect(pausedConfirmed, isFalse);
      },
    );
  });

  test(
    'INT02 F023-62/63/75: hydrateInitialIncidents, WS reconcile, & mergeAndFilterIncidents freshness',
    () async {
      final fakeCh = FakeWebSocketChannel();
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        client: MockClient((req) async {
          if (req.url.path == '/api/incidents') {
            return http.Response(
              jsonEncode([
                {
                  'id': 'inc-hyd-1',
                  'title': 'Pohon',
                  'category': 'facility',
                  'urgency': 'P2',
                  'status': 'broadcast',
                  'latitude': -6.36,
                  'longitude': 106.83,
                  'created_at': '2026-11-14T12:00:00Z',
                },
              ]),
              200,
            );
          }
          if (req.url.path == '/api/incidents/inc-hyd-1') {
            return http.Response(
              jsonEncode({
                'id': 'inc-hyd-1',
                'title': 'Pohon',
                'category': 'facility',
                'urgency': 'P1',
                'status': 'accepted',
                'accepted_by': 'vol-ahmad',
                'latitude': -6.36,
                'longitude': 106.83,
                'created_at': '2026-11-14T12:00:00Z',
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      );
      final auth = AuthSessionService(api: api, inMemoryOnly: true)
        ..sessionNotifier.value = const AuthSession(
          accessToken: 'tok-rep',
          userId: 'usr-rep',
          username: 'rep',
          displayName: 'Rep',
          role: 'reporter',
          roleOrDefault: 'reporter',
          verified: true,
        );
      final loc = LiveLocationController(
        locationService: _FixedReadyLocationService(),
        api: api,
        authSession: auth,
        enablePositionStream: false,
      );
      final sock = CoordinationSocket(
        url: 'ws://127.0.0.1:8000/ws/alerts',
        channelFactory: (_) => fakeCh,
      )..connect();
      final coherence = ReporterCoherenceController(
        api: api,
        authSession: auth,
        liveLocation: loc,
        socket: sock,
      );

      await coherence.hydrateInitialIncidents();
      expect(coherence.recentIncidents.single.id, 'inc-hyd-1');
      expect(coherence.recentIncidents.single.status, 'broadcast');

      fakeCh.incoming.add(
        jsonEncode({
          'type': 'incident.assignment_accepted',
          'id': 'inc-hyd-1',
          'status': 'accepted',
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(coherence.recentIncidents.single.acceptedBy, 'vol-ahmad');
      expect(coherence.recentIncidents.single.urgency, 'P1');

      // mergeAndFilterIncidents prefers fresher accepted state over stale broadcast server row & hides cancelled in active
      final staleBroadcast = coherence.recentIncidents.single.copyWith(
        status: 'broadcast',
      );
      final cancelled = coherence.recentIncidents.single.copyWith(
        id: 'inc-can',
        status: 'cancelled',
      );
      final filtered = mergeAndFilterIncidents(
        serverIncidents: [staleBroadcast, cancelled],
        coherence: coherence,
        filter: 'active',
      );
      expect(filtered.map((i) => i.id).toList(), ['inc-hyd-1']);
      expect(filtered.single.status, 'accepted');

      coherence.dispose();
      sock.dispose();
      loc.dispose();
      auth.dispose();
      api.dispose();
    },
  );

  test(
    'INT10-PART-A: acquireInitialPosition(requestPermission: true) preserves manual pin & buffers early WS events',
    () async {
      final fakeCh = FakeWebSocketChannel();
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        client: MockClient((req) async => http.Response('{}', 200)),
      );
      final auth = AuthSessionService(api: api, inMemoryOnly: true);
      final loc = LiveLocationController(
        locationService: _FixedReadyLocationService(),
        api: api,
        authSession: auth,
        enablePositionStream: false,
      );
      await loc.setManualPoint(
        const LatLng(-6.3651, 106.8312),
        locationName: 'Posko Manual',
      );
      await loc.acquireInitialPosition(requestPermission: true);
      expect(loc.locationSource, 'manual');
      expect(loc.currentPoint?.latitude, closeTo(-6.3651, 1e-5));

      final sock = CoordinationSocket(
        url: 'ws://127.0.0.1:8000/ws/alerts',
        channelFactory: (_) => fakeCh,
      )..connect();
      final coherence = ReporterCoherenceController(
        api: api,
        authSession: auth,
        liveLocation: loc,
        socket: sock,
      );

      // Early WS event arriving before local SOS response is buffered and replayed cleanly
      coherence.applyPipelineEvent({
        'id': 'inc-early-1',
        'status': 'accepted',
        'accepted_by': 'vol-early',
        'accepted_volunteers': ['vol-early'],
        'offered_volunteers': ['vol-early'],
        'stage_timestamps': {
          'acknowledged': '2026-11-15T01:00:00Z',
          'accepted': '2026-11-15T01:00:05Z',
        },
      });
      expect(coherence.recentIncidents, isEmpty);

      coherence.recordLocalIncident(
        Incident(
          id: 'inc-early-1',
          title: 'Darurat',
          description: 'Uji urutan event awal',
          category: 'medis',
          urgency: 'P1',
          status: 'acknowledged',
          latitude: -6.3651,
          longitude: 106.8312,
          createdAt: DateTime.utc(2026, 11, 15, 1),
        ),
      );
      expect(coherence.recentIncidents.single.status, 'accepted');
      expect(coherence.recentIncidents.single.acceptedBy, 'vol-early');
      expect(coherence.recentIncidents.single.acceptedVolunteers, [
        'vol-early',
      ]);

      coherence.dispose();
      sock.dispose();
      loc.dispose();
      auth.dispose();
      api.dispose();
    },
  );

  test(
    'failed initial hydration does not lock _hydrated and recovers on subsequent refresh',
    () async {
      var failFetch = true;
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        client: MockClient((req) async {
          if (req.url.path == '/api/incidents') {
            if (failFetch) return http.Response('{"detail":"backend unavailable"}', 503);
            return http.Response(
              jsonEncode([
                {
                  'id': 'inc-rec-1',
                  'title': 'Tiang Listrik Miring',
                  'category': 'facility',
                  'urgency': 'P2',
                  'status': 'broadcast',
                  'latitude': -6.36,
                  'longitude': 106.83,
                  'created_at': '2026-11-20T12:00:00Z',
                },
              ]),
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      );
      final auth = AuthSessionService(api: api, inMemoryOnly: true)
        ..sessionNotifier.value = const AuthSession(
          accessToken: 'tok-rep',
          userId: 'usr_wahibjosh',
          username: 'wahibjosh',
          displayName: 'Wahib Josh',
          role: 'reporter',
          roleOrDefault: 'reporter',
          verified: true,
        );
      final loc = LiveLocationController(
        locationService: _FixedReadyLocationService(),
        api: api,
        authSession: auth,
        enablePositionStream: false,
      );
      final coherence = ReporterCoherenceController(api: api, authSession: auth, liveLocation: loc);

      final firstOk = await coherence.hydrateInitialIncidents();
      expect(firstOk, isFalse);
      expect(coherence.lastHydrationError, isNotNull);
      expect(coherence.recentIncidents, isEmpty);

      failFetch = false;
      await coherence.refreshActiveIncidents();
      expect(coherence.lastHydrationError, isNull);
      expect(coherence.recentIncidents.map((i) => i.id).toList(), ['inc-rec-1']);

      coherence.dispose();
      loc.dispose();
      auth.dispose();
      api.dispose();
    },
  );

  test(
    'refreshActiveIncidents batches >5 active incidents into 1 GET /api/incidents instead of per-ticket fanout',
    () async {
      final paths = <String>[];
      final sampleRows = List.generate(
        8,
        (idx) => {
          'id': 'inc-batch-$idx',
          'title': 'Insiden $idx',
          'category': 'facility',
          'urgency': 'P2',
          'status': 'broadcast',
          'latitude': -6.36,
          'longitude': 106.83,
          'created_at': '2026-11-20T12:00:00Z',
        },
      );
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        client: MockClient((req) async {
          paths.add(req.url.path);
          return http.Response(jsonEncode(sampleRows), 200);
        }),
      );
      final auth = AuthSessionService(api: api, inMemoryOnly: true)
        ..sessionNotifier.value = const AuthSession(
          accessToken: 'tok-rep',
          userId: 'usr_wahibjosh',
          username: 'wahibjosh',
          displayName: 'Wahib Josh',
          role: 'reporter',
          roleOrDefault: 'reporter',
          verified: true,
        );
      final loc = LiveLocationController(
        locationService: _FixedReadyLocationService(),
        api: api,
        authSession: auth,
        enablePositionStream: false,
      );
      final coherence = ReporterCoherenceController(api: api, authSession: auth, liveLocation: loc);

      await coherence.hydrateInitialIncidents();
      paths.clear();
      await coherence.refreshActiveIncidents();
      expect(paths, ['/api/incidents']);

      coherence.dispose();
      loc.dispose();
      auth.dispose();
      api.dispose();
    },
  );

  test(
    'adoptServerIncidents converges Map data to SosScreenController and clears homeTicketsError',
    () async {
      final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((_) async => http.Response('{"detail":"timeout"}', 503)));
      final auth = AuthSessionService(api: api, inMemoryOnly: true)
        ..sessionNotifier.value = const AuthSession(
          accessToken: 'tok-rep', userId: 'usr_wahibjosh', username: 'wahibjosh', displayName: 'Wahib Josh', role: 'reporter', roleOrDefault: 'reporter', verified: true,
        );
      final loc = LiveLocationController(locationService: _FixedReadyLocationService(), api: api, authSession: auth, enablePositionStream: false);
      final coherence = ReporterCoherenceController(api: api, authSession: auth, liveLocation: loc);
      final sos = SosScreenController(api: api, authSession: auth, liveLocation: loc, coherence: coherence);

      await sos.refreshHomeTickets();
      expect(sos.homeTicketsError, isNotNull);
      expect(sos.homeTicketEntries, isEmpty);

      coherence.adoptServerIncidents([
        Incident(id: 'inc-map-sync', title: 'Pohon Tumbang', description: 'Pohon tumbang di jalan', category: 'accident', urgency: 'P1', status: 'broadcast', latitude: -6.36, longitude: 106.82, createdAt: DateTime.utc(2026, 11, 21)),
      ]);
      expect(coherence.lastHydrationError, isNull);
      expect(sos.homeTicketsError, isNull);
      expect(sos.homeTicketEntries.map((e) => e.incident.id).toList(), ['inc-map-sync']);

      sos.dispose(); coherence.dispose(); loc.dispose(); auth.dispose(); api.dispose();
    },
  );

  testWidgets('ParticipantRouteCoordinator skips background /participants polling when livePollingEnabled is false', (tester) async {
    var hits = 0;
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((req) async { hits++; return http.Response('{"volunteers":[]}', 200); }));
    final coord = ParticipantRouteCoordinator(vsync: const TestVSync(), cache: RoutePrefetchCache());
    final inc = Incident(id: 'inc-hidden-tab', title: 'Test', description: 'Butuh bantuan', category: 'sos', urgency: 'P1', status: 'accepted', latitude: -6.36, longitude: 106.82, createdAt: DateTime.utc(2026, 11, 21));
    coord.sync(incident: inc, api: api, authHeader: 'Bearer x', directoryAvatars: const {}, livePins: const [], skipSelfUserId: null, refreshEpoch: 0, reducedMotion: false, isMounted: () => true, onLoaded: (_, __) {}, livePollingEnabled: false);
    await tester.pump(const Duration(seconds: 6));
    expect(hits, 0);
    coord.dispose(); api.dispose();
  });
}
