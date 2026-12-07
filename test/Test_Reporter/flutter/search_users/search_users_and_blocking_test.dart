import 'dart:convert';

import 'package:commencys/screens/search_users/search_users_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/calls/call_models.dart';
import 'package:commencys/services/calls/call_signaling_controller.dart';
import 'package:commencys/services/relations/user_relations_controller.dart';
import 'package:commencys/widgets/sos/home/ticket_pile/last_event_time_formatter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

AuthSessionService _authedSession(ApiClient api) => AuthSessionService(api: api, inMemoryOnly: true)
  ..sessionNotifier.value = const AuthSession(
    userId: 'usr_me_1',
    username: 'me_user',
    displayName: 'Saya Relawan',
    role: 'volunteer',
    roleOrDefault: 'volunteer',
    verified: true,
    accessToken: 'tok_me',
  );

void main() {
  test('formatLastEventElapsed renders compact non-bold elapsed units like 1m 2d 3h ago', () {
    final now = DateTime.utc(2026, 11, 28, 12, 0, 0);
    expect(formatLastEventElapsed('2026-10-27T09:00:00Z', now: now), '1m 2d 3h ago');
    expect(formatLastEventElapsed('2026-11-26T09:00:00Z', now: now), '2d 3h ago');
    expect(formatLastEventElapsed('2026-11-28T09:00:00Z', now: now), '3h ago');
    expect(formatLastEventElapsed('2026-11-28T11:45:00Z', now: now), '15min ago');
    expect(formatLastEventElapsed('2026-11-28T11:59:40Z', now: now), 'just now');
  });

  testWidgets('Search Users empty state renders frameless header, shadowed search bar, and dimmed loupe with no outer box', (tester) async {
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((req) async {
      if (req.url.path == '/api/users/encounters') return http.Response('{"items":[],"total":0}', 200);
      if (req.url.path == '/api/users/relations') return http.Response('{"muted_users":[],"blocked_users":[],"blocked_by_users":[],"event_call_blocks":[],"version":1}', 200);
      return http.Response('{}', 404);
    }));
    final auth = _authedSession(api), rel = UserRelationsController(api: api, authSession: auth);
    addTearDown(() { rel.dispose(); auth.dispose(); api.dispose(); });

    await tester.pumpWidget(MaterialApp(home: SearchUsersScreen(api: api, authSession: auth, relations: rel)));
    await tester.pumpAndSettle();

    final title = tester.widget<Text>(find.byKey(const Key('search_users_title')));
    final subtitle = tester.widget<Text>(find.byKey(const Key('search_users_subtitle')));
    expect(title.data, 'Search Users');
    expect(title.style?.fontWeight, FontWeight.w800);
    expect(subtitle.style?.fontWeight, FontWeight.w400);
    expect(find.byKey(const Key('search_users_bar_box')), findsOneWidget);
    expect(find.byKey(const Key('search_users_empty_state')), findsOneWidget);
    expect(find.byIcon(Icons.search_rounded), findsNWidgets(2));
  });

  testWidgets('Search Users shows CAD-style rows without chevron, opens full profile with zero Call button and 2 synced toggles', (tester) async {
    var muted = true, blocked = true;
    final calls = <String>[];
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      if (req.url.path == '/api/users/relations') {
        return http.Response(jsonEncode({'muted_users': [if (muted) 'usr_budi'], 'blocked_users': [if (blocked) 'usr_budi'], 'blocked_by_users': [], 'event_call_blocks': [], 'version': 2}), 200);
      }
      if (req.url.path == '/api/users/usr_budi/mute') { muted = req.method == 'POST'; return http.Response(jsonEncode({'muted': muted, 'version': 3}), 200); }
      if (req.url.path == '/api/users/usr_budi/block') { blocked = req.method == 'POST'; return http.Response(jsonEncode({'blocked': blocked, 'version': 4}), 200); }
      if (req.url.path == '/api/users/encounters') {
        return http.Response(jsonEncode({
          'items': [
            {
              'user_id': 'usr_budi',
              'username': 'budi_s',
              'display_name': 'Budi Santoso',
              'role': 'volunteer',
              'joined_at': '2026-09-10T05:00:00Z',
              'bio': 'Siaga warga komplek utara',
              'profession': 'Driver',
              'interest_text': 'Logistik darurat',
              'request_ticket_count': 4,
              'volunteering_done_count': 6,
              'last_event': {'id': 'INC-9', 'title': 'Banjir Blok B', 'completed_at': '2026-10-20T05:00:00Z'},
              'is_muted_by_me': muted,
              'is_call_blocked_by_me': blocked,
            },
          ],
          'total': 1,
        }), 200);
      }
      return http.Response('{}', 404);
    }));
    final auth = _authedSession(api), rel = UserRelationsController(api: api, authSession: auth);
    addTearDown(() { rel.dispose(); auth.dispose(); api.dispose(); });
    await rel.refresh();

    await tester.pumpWidget(MaterialApp(home: SearchUsersScreen(api: api, authSession: auth, relations: rel)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('search_user_row_usr_budi')), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);

    await tester.tap(find.byKey(const Key('search_user_row_usr_budi')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('search_user_profile_modal')), findsOneWidget);
    expect(find.text('Siaga warga komplek utara'), findsOneWidget);
    expect(find.textContaining('Logistik darurat'), findsOneWidget);
    expect(find.text('Event Reported'), findsOneWidget);
    expect(find.text('Volunteering Done'), findsOneWidget);
    expect(find.text('Last Event'), findsOneWidget);
    expect(find.text('Banjir Blok B'), findsOneWidget);

    final elapsedText = tester.widget<Text>(find.byKey(const Key('ticket_profile_last_event_elapsed')));
    expect(elapsedText.style?.fontWeight, FontWeight.w400);

    // Strictly ZERO Call button or option anywhere on Search Users profile modal
    expect(find.byKey(const Key('volunteer_profile_call_btn')), findsNothing);
    expect(find.byKey(const Key('ticket_detail_call_btn')), findsNothing);
    expect(find.byIcon(Icons.call_rounded), findsNothing);
    expect(find.byIcon(Icons.videocam_rounded), findsNothing);

    // 2 global synced toggles: Hide Event + Block Call (no This Event toggle here)
    expect(find.text('Hide Event'), findsOneWidget);
    expect(find.text('Block Call'), findsOneWidget);
    expect(find.text('Block call (This Event)'), findsNothing);

    // Toggle both OFF -> antidote restores state
    await tester.ensureVisible(find.byKey(const Key('ticket_profile_mute_switch')));
    await tester.tap(find.byKey(const Key('ticket_profile_mute_switch')));
    await tester.pumpAndSettle();
    expect(calls, contains('DELETE /api/users/usr_budi/mute'));
    expect(rel.isMuted('usr_budi'), isFalse);

    await tester.ensureVisible(find.byKey(const Key('ticket_profile_block_call_switch')));
    await tester.tap(find.byKey(const Key('ticket_profile_block_call_switch')));
    await tester.pumpAndSettle();
    expect(calls, contains('DELETE /api/users/usr_budi/block'));
    expect(rel.isCallBlockedByMe('usr_budi'), isFalse);
  });

  test('CallSignalingController defaults to 20s timeout and marks outgoing unanswered call as Not answered', () async {
    final sentSignals = <String>[];
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((req) async {
      if (req.url.path == '/api/calls/ice-config') return http.Response('{"iceServers":[]}', 200);
      if (req.url.path.endsWith('/signal')) {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        sentSignals.add(body['signalType'].toString());
        return http.Response('{"ok":true,"delivered":true,"callId":"c1"}', 200);
      }
      return http.Response('{}', 200);
    }));
    final auth = _authedSession(api);
    final defaultCtrl = CallSignalingController(api: api, authSession: auth);
    expect(defaultCtrl.ringTimeout, const Duration(seconds: 20));
    defaultCtrl.dispose();

    final fastCtrl = CallSignalingController(
      api: api,
      authSession: auth,
      ringTimeout: const Duration(milliseconds: 60),
      notAnsweredDisplayDelay: Duration.zero,
    );
    final ok = await fastCtrl.startOutgoingCall(
      eventId: 'EV-1',
      targetUserId: 'usr_target_1',
      targetName: 'Target User',
      eventTitle: 'Posko',
      mediaMode: CallMediaMode.voice,
    );
    expect(ok, isTrue);
    expect(fastCtrl.phase, CallPhase.ringingOut);
    await Future<void>.delayed(const Duration(milliseconds: 140));
    expect(fastCtrl.phase, CallPhase.idle);
    expect(fastCtrl.statusMessage, 'Not answered');
    expect(sentSignals, ['offer', 'hangup']);
    fastCtrl.dispose();
    auth.dispose();
    api.dispose();
  });
}
