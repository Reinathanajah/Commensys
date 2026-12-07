import 'dart:convert';

import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/alerts/alerts_body.dart';
import 'package:commencys/screens/alerts/alerts_data_helper.dart';
import 'package:commencys/screens/alerts_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:commencys/widgets/alerts/alerts_filter_bar.dart';
import 'package:commencys/widgets/alerts/alerts_lapis_legend.dart';
import 'package:commencys/widgets/alerts/lapis_legit_stripes.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_actions.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';
import 'package:commencys/widgets/sos/home/home_ticket_front_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../Test_Support/flutter/fake_ws_channel.dart';
import '../helpers/reporter_fakes.dart';

Incident _makeIncident({
  required String id,
  required String urgency,
  required String status,
  Map<String, dynamic>? surveyMatch,
  String reporterRef = 'usr_other',
  List<String> cardStripes = const [],
}) =>
    Incident(
      id: id,
      title: 'Tiket $id',
      description: 'Deskripsi $id',
      category: 'Fasilitas',
      urgency: urgency,
      status: status,
      latitude: -6.36,
      longitude: 106.83,
      createdAt: DateTime(2026, 11, 19, 10),
      reporterRef: reporterRef,
      surveyMatch: surveyMatch,
      cardStripes: cardStripes,
    );

void main() {
  test('resolveLapisLegitStripeKeys handles all 1/2/3 stack rules and resolved override', () {
    expect(resolveLapisLegitStripeKeys(_makeIncident(id: 'a', urgency: 'P1', status: 'broadcast')), ['darurat']);
    expect(
      resolveLapisLegitStripeKeys(
        _makeIncident(id: 'b', urgency: 'P2', status: 'broadcast', surveyMatch: {'score': 0.55, 'recommended': true}),
      ),
      ['moderate', 'recommended'],
    );
    expect(
      resolveLapisLegitStripeKeys(
        _makeIncident(id: 'c', urgency: 'P1', status: 'broadcast', surveyMatch: {'score': 0.40, 'recommended': true}),
      ),
      ['darurat'],
    );
    expect(
      resolveLapisLegitStripeKeys(
        _makeIncident(id: 'd', urgency: 'P1', status: 'accepted', surveyMatch: {'score': 0.80, 'recommended': true}),
      ),
      ['darurat', 'recommended', 'accepted'],
    );
    expect(
      resolveLapisLegitStripeKeys(_makeIncident(id: 'e', urgency: 'P3', status: 'accepted')),
      ['normal', 'accepted'],
    );
    expect(
      resolveLapisLegitStripeKeys(
        _makeIncident(id: 'f', urgency: 'P1', status: 'resolved', surveyMatch: {'score': 0.90, 'recommended': true}),
      ),
      ['resolved'],
    );
  });

  test('mergeAndFilterIncidents preserves surveyMatch & recommended stripe across local status update', () {
    final api = buildIntegrate02Api({'incidents': <Map<String, dynamic>>[]});
    final authSession = AuthSessionService(api: api, inMemoryOnly: true);
    final liveLocation = LiveLocationController(
      locationService: LocationService(),
      api: api,
      authSession: authSession,
      enablePositionStream: false,
    );
    final coherence = ReporterCoherenceController(
      api: api,
      authSession: authSession,
      liveLocation: liveLocation,
    );
    final serverRec = _makeIncident(
      id: 'inc-race',
      urgency: 'P1',
      status: 'broadcast',
      surveyMatch: {'score': 0.72, 'recommended': true},
    );
    coherence.recordLocalIncident(
      _makeIncident(id: 'inc-race', urgency: 'P1', status: 'accepted'),
    );

    final merged = mergeAndFilterIncidents(
      serverIncidents: [serverRec],
      coherence: coherence,
      filter: 'all',
    );
    expect(merged, hasLength(1));
    expect(merged.first.status, 'accepted');
    expect(merged.first.surveyMatch?['score'], 0.72);
    expect(merged.first.cardStripes, ['darurat', 'recommended', 'accepted']);
    coherence.dispose();
    liveLocation.dispose();
    authSession.dispose();
    api.dispose();
  });

  testWidgets('AlertsScreen renders Lapis Legit stripes tightly flush-left & legend swatches without outer box', (tester) async {
    tester.view.physicalSize = const Size(420, 920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final state = <String, dynamic>{
      'incidents': <Map<String, dynamic>>[
        {
          'id': 'inc-rec-acc', 'title': 'Darurat Rec Ditangani', 'description': 'Desc',
          'category': 'medical', 'urgency': 'P1', 'status': 'accepted',
          'latitude': -6.36, 'longitude': 106.83, 'created_at': '2026-11-19T12:00:00Z',
          'survey_match': {'score': 0.85, 'recommended': true},
        },
        {
          'id': 'inc-norm-acc', 'title': 'Normal Ditangani', 'description': 'Desc',
          'category': 'facility', 'urgency': 'P3', 'status': 'accepted',
          'latitude': -6.36, 'longitude': 106.83, 'created_at': '2026-11-19T11:50:00Z',
        },
        {
          'id': 'inc-res', 'title': 'Tiket Selesai Override', 'description': 'Desc',
          'category': 'other', 'urgency': 'P2', 'status': 'resolved',
          'latitude': -6.36, 'longitude': 106.83, 'created_at': '2026-11-19T11:40:00Z',
          'survey_match': {'score': 0.90, 'recommended': true},
        },
      ],
    };
    final api = buildIntegrate02Api(state);
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = AuthSession.fromApiPayload({
        'access_token': 'jwt-vol',
        'user': {'id': 'usr_vol_ahmad', 'username': 'vol-ahmad', 'display_name': 'Ahmad', 'role': 'volunteer'},
      });
    final socket = CoordinationSocket(channelFactory: (_) => FakeWebSocketChannel());

    await tester.pumpWidget(MaterialApp(home: AlertsScreen(api: api, socket: socket, authSession: auth)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('alerts_lapis_legit_legend')), findsOneWidget);
    for (final key in ['darurat', 'moderate', 'normal', 'lainnya', 'recommended', 'accepted', 'resolved']) {
      expect(find.byKey(Key('alerts_lapis_legend_swatch_$key')), findsOneWidget);
    }

    // Card 1: Darurat (Merah) + Recommended (Biru) + Accepted (Pink) tightly side-by-side flush left
    final cardRect = tester.getRect(find.byKey(const Key('home_ticket_front_card_inc-rec-acc')));
    final s1Rect = tester.getRect(find.byKey(const Key('lapis_stripe_inc-rec-acc_darurat')));
    final s2Rect = tester.getRect(find.byKey(const Key('lapis_stripe_inc-rec-acc_recommended')));
    final s3Rect = tester.getRect(find.byKey(const Key('lapis_stripe_inc-rec-acc_accepted')));
    expect(s1Rect.left, cardRect.left);
    expect(s1Rect.top, cardRect.top);
    expect(s1Rect.bottom, cardRect.bottom);
    expect(s2Rect.left, s1Rect.right);
    expect(s3Rect.left, s2Rect.right);

    expect(tester.widget<Container>(find.byKey(const Key('lapis_stripe_inc-rec-acc_darurat'))).color, const Color(0xFFDC2626));
    expect(tester.widget<Container>(find.byKey(const Key('lapis_stripe_inc-rec-acc_recommended'))).color, const Color(0xFF1D4ED8));
    expect(tester.widget<Container>(find.byKey(const Key('lapis_stripe_inc-rec-acc_accepted'))).color, const Color(0xFFEC4899));

    // Card 2: Normal (Hijau Muda) + Accepted (Pink) directly in stack 2
    final normRect = tester.getRect(find.byKey(const Key('lapis_stripe_inc-norm-acc_normal')));
    final normAccRect = tester.getRect(find.byKey(const Key('lapis_stripe_inc-norm-acc_accepted')));
    expect(normAccRect.left, normRect.right);
    expect(find.byKey(const Key('lapis_stripe_inc-norm-acc_recommended')), findsNothing);

    // Card 3: Resolved overrides everything to a single Hijau Pekat (#14532D) stripe
    expect(tester.widget<Container>(find.byKey(const Key('lapis_stripe_inc-res_resolved'))).color, const Color(0xFF14532D));
    expect(find.byKey(const Key('lapis_stripe_inc-res_moderate')), findsNothing);
    expect(find.byKey(const Key('lapis_stripe_inc-res_recommended')), findsNothing);

    socket.dispose();
    auth.dispose();
    api.dispose();
  });

  testWidgets('Homepage front card stays clean (no stripes) and creator sees green Tandai Selesai between Buka Peta & Batalkan', (tester) async {
    final openOwn = _makeIncident(id: 'own-open', urgency: 'P2', status: 'broadcast', reporterRef: 'usr_owner');
    final acceptedOwn = _makeIncident(id: 'own-acc', urgency: 'P2', status: 'accepted', reporterRef: 'usr_owner');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              HomeTicketFrontCard(entry: HomeTicketEntry(incident: acceptedOwn), index: 0, total: 1),
              HomeTicketDetailActions(
                entry: HomeTicketEntry(incident: openOwn),
                userRole: 'reporter',
                currentUserId: 'usr_owner',
                isBusy: false,
                onOpenMap: () {},
                onDecision: (_) async {},
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('lapis_stripes_own-acc')), findsNothing);
    expect(find.byKey(const Key('home_ticket_detail_map_btn')), findsOneWidget);
    expect(find.byKey(const Key('home_ticket_detail_resolve_btn')), findsOneWidget);
    expect(find.byKey(const Key('home_ticket_detail_cancel_btn')), findsOneWidget);
    final openResolve = tester.widget<TextButton>(find.byKey(const Key('home_ticket_detail_resolve_btn')));
    expect(openResolve.onPressed, isNotNull);
    final openResolveText = tester.widget<Text>(find.descendant(of: find.byKey(const Key('home_ticket_detail_resolve_btn')), matching: find.text('Tandai Selesai')));
    expect(openResolveText.style?.color, const Color(0xFF15803D));
    expect(openResolveText.style?.fontFamily, 'Arial');
    expect(openResolveText.style?.fontWeight, FontWeight.w700);
    final mapCenter = tester.getCenter(find.byKey(const Key('home_ticket_detail_map_btn')));
    final resCenter = tester.getCenter(find.byKey(const Key('home_ticket_detail_resolve_btn')));
    final canCenter = tester.getCenter(find.byKey(const Key('home_ticket_detail_cancel_btn')));
    expect(resCenter.dx, greaterThan(mapCenter.dx));
    expect(canCenter.dx, greaterThan(resCenter.dx));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeTicketDetailActions(
            entry: HomeTicketEntry(incident: acceptedOwn),
            userRole: 'reporter',
            currentUserId: 'usr_owner',
            isBusy: false,
            onOpenMap: () {},
            onDecision: (_) async {},
          ),
        ),
      ),
    );
    expect(tester.widget<TextButton>(find.byKey(const Key('home_ticket_detail_cancel_btn'))).onPressed, isNull);
    final resolveBtn = tester.widget<TextButton>(find.byKey(const Key('home_ticket_detail_resolve_btn')));
    expect(resolveBtn.onPressed, isNotNull);
    final resolveText = tester.widget<Text>(find.descendant(of: find.byKey(const Key('home_ticket_detail_resolve_btn')), matching: find.text('Tandai Selesai')));
    expect(resolveText.style?.color, const Color(0xFF15803D));
  });

  testWidgets('AlertsFilterBar inverts white/black pills cleanly and LapisLegitLegend renders 4 left + 3 right rows', (tester) async {
    tester.view.physicalSize = const Size(420, 920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    var currentFilter = 'all';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: const Color(0xFF0A1938),
          body: StatefulBuilder(
            builder: (_, setState) => Column(
              children: [
                AlertsFilterBar(
                  selectedFilter: currentFilter,
                  isVolunteer: false,
                  onSelect: (next) => setState(() => currentFilter = next),
                ),
                const AlertsLapisLegitLegend(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Finder filterLabel(String label) => find.descendant(of: find.byType(AlertsFilterBar), matching: find.text(label));

    BoxDecoration pillDecoration(String label) {
      final pill = tester.widget<AnimatedContainer>(
        find.ancestor(of: filterLabel(label), matching: find.byType(AnimatedContainer)).first,
      );
      return pill.decoration! as BoxDecoration;
    }

    expect(pillDecoration('Semua').color, Colors.black);
    expect(pillDecoration('Semua').border?.top.color, Colors.white);
    expect(tester.widget<Text>(filterLabel('Semua')).style?.color, Colors.white);
    for (final other in ['Aktif', 'Tiket Saya', 'Ditangani', 'Selesai']) {
      expect(pillDecoration(other).color, Colors.white);
      expect(pillDecoration(other).border?.top.color, Colors.black);
      expect(tester.widget<Text>(filterLabel(other)).style?.color, Colors.black);
    }

    await tester.tap(filterLabel('Aktif'));
    await tester.pumpAndSettle();
    expect(pillDecoration('Aktif').color, Colors.black);
    expect(pillDecoration('Aktif').border?.top.color, Colors.white);
    expect(tester.widget<Text>(filterLabel('Aktif')).style?.color, Colors.white);
    expect(pillDecoration('Semua').color, Colors.white);
    expect(pillDecoration('Semua').border?.top.color, Colors.black);

    Offset swatchPos(String key) => tester.getTopLeft(find.byKey(Key('alerts_lapis_legend_swatch_$key')));
    final darurat = swatchPos('darurat');
    final moderate = swatchPos('moderate');
    final normal = swatchPos('normal');
    final lainnya = swatchPos('lainnya');
    final rec = swatchPos('recommended');
    final acc = swatchPos('accepted');
    final res = swatchPos('resolved');

    expect(darurat.dy, moreOrLessEquals(rec.dy, epsilon: 1.0));
    expect(moderate.dy, moreOrLessEquals(acc.dy, epsilon: 1.0));
    expect(normal.dy, moreOrLessEquals(res.dy, epsilon: 1.0));
    expect(lainnya.dy, greaterThan(normal.dy));
    expect(rec.dx, greaterThan(darurat.dx + 120));
    expect(darurat.dx, moreOrLessEquals(lainnya.dx, epsilon: 1.0));
    expect(rec.dx, moreOrLessEquals(res.dx, epsilon: 1.0));
  });

  testWidgets('Incident.fromMap coerces integer voice_duration=0 cleanly & AlertsScreen hides raw error box', (tester) async {
    final zeroDur = Incident.fromMap({'id': 'inc-zero-vd', 'voice_duration': 0, 'title': 'Tes Aman', 'created_at': '2026-11-19T10:00:00Z'});
    expect(zeroDur.voiceDuration, isNull);
    final intDur = Incident.fromMap({'id': 'inc-12-vd', 'voice_duration': 12});
    expect(intDur.voiceDuration, '00:12');

    final api = buildIntegrate02Api({
      'incidents': [
        {
          'id': 'inc-live-0', 'title': 'Air Meluap', 'description': 'Genangan ringan', 'category': 'Fasilitas',
          'urgency': 'P3', 'status': 'broadcast', 'latitude': -6.36, 'longitude': 106.83,
          'created_at': '2026-11-19T10:00:00Z', 'voice_duration': 0, 'is_voice_note': false,
        },
      ],
    });
    final socket = CoordinationSocket(channelFactory: (_) => FakeWebSocketChannel());
    await tester.pumpWidget(MaterialApp(home: AlertsScreen(api: api, socket: socket)));
    await tester.pumpAndSettle();

    expect(find.text('Air Meluap'), findsOneWidget);
    expect(find.textContaining('Gagal memuat laporan'), findsNothing);
    expect(find.textContaining('TypeError'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlertsScreenBody(
            api: api,
            filter: 'all',
            errorMessage: 'Gagal memuat laporan: synthetic',
            loading: false,
            items: const [],
            onSelectFilter: (_) {},
            onRefresh: () async {},
            onPerformAction: (_) async {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Gagal memuat laporan'), findsNothing);
    expect(find.text('Coba lagi'), findsNothing);
    socket.dispose();
    api.dispose();
  });

  testWidgets('AlertsScreen Tiket Saya moves Tandai Selesai directly to Selesai tab & purges Batalkan realtime without extra GET storms', (tester) async {
    var listFetchCount = 0;
    var singleFetchCount = 0;
    final rows = <Map<String, dynamic>>[
      {
        'id': 'inc-res-1', 'title': 'Pipa Bocor', 'description': 'Genangan air', 'category': 'Fasilitas',
        'urgency': 'P2', 'status': 'broadcast', 'reporter_ref': 'usr_owner',
        'latitude': -6.36, 'longitude': 106.83, 'created_at': '2026-11-20T10:00:00Z',
      },
      {
        'id': 'inc-can-1', 'title': 'Lampu Redup', 'description': 'Tiang mati', 'category': 'Fasilitas',
        'urgency': 'P3', 'status': 'broadcast', 'reporter_ref': 'usr_owner',
        'latitude': -6.361, 'longitude': 106.831, 'created_at': '2026-11-20T09:00:00Z',
      },
    ];
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/incidents' && req.method == 'GET') {
          listFetchCount++;
          return http.Response(jsonEncode(rows), 200);
        }
        if (req.url.path == '/api/incidents/inc-res-1/resolve') {
          rows[0]['status'] = 'resolved';
          rows[0]['card_stripes'] = ['resolved'];
          return http.Response(jsonEncode(rows[0]), 200);
        }
        if (req.url.path == '/api/incidents/inc-can-1/cancel') {
          rows.removeWhere((r) => r['id'] == 'inc-can-1');
          return http.Response(jsonEncode({'id': 'inc-can-1', 'status': 'cancelled', 'purged': true, 'purged_by_reporter': true}), 200);
        }
        if (req.url.path.startsWith('/api/incidents/inc-') && !req.url.path.endsWith('/reporter-profile') && !req.url.path.endsWith('/participants')) {
          singleFetchCount++;
          return http.Response('{"detail":"Not found"}', 404);
        }
        return http.Response('{}', 200);
      }),
    );
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = AuthSession.fromApiPayload({
        'access_token': 'jwt-own',
        'user': {'id': 'usr_owner', 'username': 'wahib', 'display_name': 'Wahib', 'role': 'reporter'},
      });
    final channel = FakeWebSocketChannel();
    final socket = CoordinationSocket(url: 'ws://127.0.0.1:8000/ws/alerts', channelFactory: (_) => channel)..connect();
    final loc = LiveLocationController(locationService: LocationService(), api: api, authSession: auth, enablePositionStream: false);
    final coherence = ReporterCoherenceController(api: api, authSession: auth, liveLocation: loc, socket: socket);

    await tester.pumpWidget(MaterialApp(home: AlertsScreen(api: api, socket: socket, authSession: auth, coherence: coherence)));
    await tester.pumpAndSettle();
    final initialListFetches = listFetchCount;
    final initialSingleFetches = singleFetchCount;

    await tester.tap(find.byKey(const Key('alerts_filter_pill_mine')));
    await tester.pump();
    expect(find.text('Pipa Bocor'), findsOneWidget);
    expect(find.text('Lampu Redup'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ticket_detail_arrow_inc-res-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home_ticket_detail_resolve_btn')));
    await tester.pumpAndSettle();

    // Auto-moved to Selesai tab without triggering extra full GET /api/incidents refresh
    expect(listFetchCount, initialListFetches);
    expect(find.text('Pipa Bocor'), findsOneWidget);
    expect(find.text('Finished'), findsOneWidget);
    expect(find.text('Lampu Redup'), findsNothing);

    await tester.tap(find.byKey(const Key('alerts_filter_pill_mine')));
    await tester.pump();
    expect(find.text('Pipa Bocor'), findsNothing);
    expect(find.text('Lampu Redup'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ticket_detail_arrow_inc-can-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home_ticket_detail_cancel_btn')));
    await tester.pumpAndSettle();

    // Emit matching WS purged frame too -> must NOT fetch 404 or restore cancelled ticket
    channel.incoming.add(jsonEncode({'type': 'incident.cancelled', 'id': 'inc-can-1', 'status': 'cancelled', 'purged': true, 'purged_by_reporter': true}));
    await tester.pumpAndSettle();

    expect(listFetchCount, initialListFetches);
    expect(singleFetchCount, initialSingleFetches);
    expect(find.text('Lampu Redup'), findsNothing);
    expect(coherence.recentIncidents.where((i) => i.id == 'inc-can-1'), isEmpty);

    await tester.tap(find.byKey(const Key('alerts_filter_pill_all')));
    await tester.pump();
    expect(find.text('Lampu Redup'), findsNothing);
    expect(find.text('Pipa Bocor'), findsOneWidget);

    coherence.dispose();
    loc.dispose();
    socket.dispose();
    auth.dispose();
    api.dispose();
  });
}
