import 'dart:async';
import 'dart:convert';

import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/alerts/alerts_spotlight_helper.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/calls/call_models.dart';
import 'package:commencys/services/relations/user_relations_controller.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/sos/home/home_see_ticket_pile.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_dialog.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeCoordSocket extends CoordinationSocket {
  final _ctrl = StreamController<Map<String, dynamic>>.broadcast();
  _FakeCoordSocket() : super(url: 'ws://127.0.0.1:8000/ws/alerts');
  @override Stream<Map<String, dynamic>> get messages => _ctrl.stream;
  void emit(Map<String, dynamic> frame) => _ctrl.add(frame);
  @override Future<void> dispose() async => _ctrl.close();
}

Incident _sampleIncident() => Incident.fromMap({'id': 'INC-REL-1', 'title': 'Kabel Gang Putus', 'description': 'Bahaya di jalan', 'category': 'facility', 'urgency': 'P2', 'status': 'broadcast', 'reporter_ref': 'usr_rep_1', 'reporter_name': 'Reinathan Ezkhiel', 'latitude': -6.364, 'longitude': 106.828, 'created_at': '2026-11-18T02:00:00Z'});

AuthSessionService _sessionSvc(ApiClient api) => AuthSessionService(api: api, inMemoryOnly: true)..sessionNotifier.value = const AuthSession(userId: 'usr_vol_2', username: 'vol_2', displayName: 'Relawan Dua', role: 'volunteer', roleOrDefault: 'volunteer', verified: true, accessToken: 'tok_vol');

void main() {
  testWidgets('Reporter See Profile shows 3 toggles, Hide event genie-outs dialog & hides pile, and Block call stays call-scoped', variant: TargetPlatformVariant.only(TargetPlatform.android), (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    var muted = false, blockedAll = false, blockedEvent = false;
    addTearDown(() { tester.view.resetPhysicalSize(); tester.view.resetDevicePixelRatio(); });

    final calls = <String>[];
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      if (req.url.path == '/api/users/relations') {
        return http.Response(jsonEncode({
          'muted_users': [if (muted) 'usr_rep_1'],
          'blocked_users': [if (blockedAll) 'usr_rep_1'],
          'blocked_by_users': [],
          'event_call_blocks': [if (blockedEvent) {'event_id': 'INC-REL-1', 'blocked_user_id': 'usr_rep_1'}],
          'version': 2,
        }), 200);
      }
      if (req.url.path == '/api/users/usr_rep_1/mute') { muted = req.method == 'POST'; return http.Response(jsonEncode({'muted': muted, 'version': 3}), 200); }
      if (req.url.path == '/api/users/usr_rep_1/block') { blockedAll = req.method == 'POST'; return http.Response(jsonEncode({'blocked': blockedAll, 'version': 4}), 200); }
      if (req.url.path == '/api/events/INC-REL-1/calls/block/usr_rep_1') { blockedEvent = req.method == 'POST'; return http.Response(jsonEncode({'blocked': blockedEvent, 'version': 5}), 200); }
      if (req.url.path == '/api/users/encounters/record') return http.Response(jsonEncode({'ok': true}), 200);
      if (req.url.path == '/api/incidents/INC-REL-1/reporter-profile') {
        return http.Response(jsonEncode({
          'incident_id': 'INC-REL-1', 'user_id': 'usr_rep_1', 'display_name': 'Reinathan Ezkhiel',
          'bio': 'Koordinator RW 01', 'interest_text': 'Fasilitas umum',
          'last_event': {'id': 'INC-REL-1', 'title': 'Kabel Gang Putus', 'completed_at': '2026-11-18T02:00:00Z'},
          'is_muted_by_me': muted, 'is_call_blocked_by_me': blockedAll, 'is_event_call_blocked_by_me': blockedEvent,
          'request_ticket_count': 3, 'volunteering_done_count': 1,
        }), 200);
      }
      return http.Response('{}', 404);
    }));
    final auth = _sessionSvc(api), sock = _FakeCoordSocket(), rel = UserRelationsController(api: api, authSession: auth, socket: sock);
    addTearDown(() { rel.dispose(); sock.dispose(); api.dispose(); });

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: HomeSeeTicketPile(
      entries: [HomeTicketEntry(incident: _sampleIncident())], isLoading: false, userRole: 'volunteer',
      currentUserId: 'usr_vol_2', api: api, authSession: auth, relations: rel, onRefresh: () {},
    )))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('home_ticket_pile')), findsOneWidget);

    await tester.tap(find.text('Kabel Gang Putus'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ticket_detail_see_profile_btn')));
    await tester.pumpAndSettle();

    expect(calls, contains('POST /api/users/encounters/record'));
    expect(find.text('Hide event'), findsOneWidget);
    expect(find.text('Block call (This Event)'), findsOneWidget);
    expect(find.text('Block call (All)'), findsOneWidget);

    // Toggle Block call (This Event) -> persists event-scoped block without hiding pile
    await tester.ensureVisible(find.byKey(const Key('ticket_profile_block_event_call_switch')));
    await tester.tap(find.byKey(const Key('ticket_profile_block_event_call_switch')));
    await tester.pumpAndSettle();
    expect(calls, contains('POST /api/events/INC-REL-1/calls/block/usr_rep_1'));
    expect(rel.isEventCallBlockedByMe('usr_rep_1', 'INC-REL-1'), isTrue);
    expect(rel.isEventCallBlockedByMe('usr_rep_1', 'INC-OTHER-2'), isFalse);

    // Toggle Block call (All) -> persists global call block without hiding event cards
    await tester.ensureVisible(find.byKey(const Key('ticket_profile_block_call_switch')));
    await tester.tap(find.byKey(const Key('ticket_profile_block_call_switch')));
    await tester.pumpAndSettle();
    expect(calls, contains('POST /api/users/usr_rep_1/block'));
    expect(rel.isCallBlockedByMe('usr_rep_1'), isTrue);
    expect(rel.isAuthorHidden('usr_rep_1'), isFalse);

    // Toggle Hide event -> immediately closes/genie-outs dialog & removes event from Home pile
    await tester.ensureVisible(find.byKey(const Key('ticket_profile_mute_switch')));
    await tester.tap(find.byKey(const Key('ticket_profile_mute_switch')));
    await tester.pumpAndSettle();
    expect(calls, contains('POST /api/users/usr_rep_1/mute'));
    expect(rel.isMuted('usr_rep_1'), isTrue);
    expect(find.byKey(const Key('ticket_detail_profile_view')), findsNothing);
    expect(find.byKey(const Key('home_ticket_pile')), findsNothing);
  });

  testWidgets('Shadow-block never disables Call button for blocked caller so 20s Calling -> Not answered flow runs', (tester) async {
    final startedCalls = <CallMediaMode>[];
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((req) async {
      if (req.url.path == '/api/users/relations') return http.Response('{"muted_users":[],"blocked_users":[],"blocked_by_users":["usr_rep_1"],"event_call_blocks":[],"version":1}', 200);
      if (req.url.path == '/api/incidents/INC-REL-1/reporter-profile') {
        return http.Response(jsonEncode({'incident_id': 'INC-REL-1', 'user_id': 'usr_rep_1', 'display_name': 'Reinathan Ezkhiel', 'is_blocked_by_reporter': false, 'is_call_blocked': false}), 200);
      }
      return http.Response('{}', 404);
    }));
    final auth = _sessionSvc(api), sock = _FakeCoordSocket(), rel = UserRelationsController(api: api, authSession: auth, socket: sock);
    addTearDown(() { rel.dispose(); sock.dispose(); api.dispose(); });
    await rel.refresh();

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomeTicketDetailDialog(
      entry: HomeTicketEntry(incident: _sampleIncident().copyWith(status: 'accepted', acceptedVolunteers: const ['usr_vol_2'])),
      userRole: 'volunteer', currentUserId: 'usr_vol_2', api: api, authSession: auth, relations: rel,
      onStartCall: (mode, _) async { startedCalls.add(mode); return false; },
    ))));
    await tester.pumpAndSettle();

    // Even when target blocked caller, caller can still tap Call & start outgoing call (shadow-blocked on backend)
    await tester.tap(find.byKey(const Key('ticket_detail_call_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ticket_detail_voice_call_btn')));
    await tester.pumpAndSettle();
    expect(startedCalls, [CallMediaMode.voice]);
  });

  testWidgets('Hide event hides author across every Alerts filter and Home pile while Block call keeps events visible', (tester) async {
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((req) async {
      if (req.url.path == '/api/users/relations') {
        return http.Response('{"muted_users":["usr_hidden_rep"],"blocked_users":["usr_call_blk_rep"],"blocked_by_users":[],"event_call_blocks":[],"version":1}', 200);
      }
      return http.Response('{}', 404);
    }));
    final auth = _sessionSvc(api), sock = _FakeCoordSocket(), rel = UserRelationsController(api: api, authSession: auth, socket: sock);
    addTearDown(() { rel.dispose(); sock.dispose(); api.dispose(); });
    await rel.refresh();

    final hiddenInc = Incident.fromMap({..._sampleIncident().toMap(), 'id': 'INC-HIDE-1', 'reporter_ref': 'usr_hidden_rep', 'status': 'accepted', 'accepted_volunteer_ids': ['usr_vol_2'], 'recommended': true});
    final callBlkInc = Incident.fromMap({..._sampleIncident().toMap(), 'id': 'INC-KEEP-BLK', 'reporter_ref': 'usr_call_blk_rep', 'status': 'accepted', 'accepted_volunteer_ids': ['usr_vol_2'], 'recommended': true});
    final source = [hiddenInc, callBlkInc];

    for (final filter in const ['all', 'active', 'mine', 'accepted', 'resolved', 'recommended', 'tasks']) {
      final list = filter == 'resolved'
          ? [hiddenInc.copyWith(status: 'resolved'), callBlkInc.copyWith(status: 'resolved')]
          : source;
      final out = filterAlertsWithRelations(serverIncidents: list, coherence: null, relations: rel, filter: filter, currentUserId: 'usr_vol_2');
      expect(out.map((e) => e.id).toList(), ['INC-KEEP-BLK'], reason: 'Failed filter=$filter');
    }

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomeSeeTicketPile(
      entries: [HomeTicketEntry(incident: hiddenInc), HomeTicketEntry(incident: callBlkInc)],
      isLoading: false, userRole: 'volunteer', currentUserId: 'usr_vol_2', relations: rel, onRefresh: () {},
    ))));
    await tester.pumpAndSettle();
    expect(find.text('1'), findsOneWidget);
  });
}
