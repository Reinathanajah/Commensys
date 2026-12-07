import 'dart:convert';

import 'package:commencys/models/incident.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/calls/call_models.dart';
import 'package:commencys/services/phone/phone_dialer_service.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:commencys/widgets/profile/commensys_avatar.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_dialog.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  Incident buildIncident({String phone = '-'}) => Incident.fromMap({
    'id': 'INC-PROF-1', 'title': 'Tiang Listrik Miring di Gang Tiga', 'description': 'Perlu pengecekan jalur segera',
    'category': 'facility', 'urgency': 'P2', 'status': 'accepted', 'reporter_ref': 'usr_rep_1',
    'reporter_name': 'Reinathan Ezkhiel', 'reporter_phone': phone, 'accepted_volunteer_ids': ['usr_vol_2'],
    'latitude': -6.364, 'longitude': 106.828, 'created_at': '2026-11-18T02:00:00Z', 'triage_status': 'completed', 'ai_confidence': 0.85,
  });

  test('sanitizeDialablePhone validates and compacts phone numbers strictly', () {
    expect(sanitizeDialablePhone('+62 811-7998-790'), '+628117998790');
    expect(sanitizeDialablePhone('0812(3456)789'), '08123456789');
    expect(sanitizeDialablePhone('-'), isNull);
    expect(sanitizeDialablePhone('0812-9844-XXXX'), isNull);
    expect(sanitizeDialablePhone('tel:+62812'), isNull);
  });

  testWidgets('Call & See Profile white borderless textured buttons sit above AI Notes and transition smoothly', variant: TargetPlatformVariant.only(TargetPlatform.android), (tester) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1.0;
    final startedCalls = <(CallMediaMode, String)>[];
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final mockClient = MockClient((req) async {
      if (req.url.path == '/api/incidents/INC-PROF-1/reporter-profile') {
        return http.Response(jsonEncode({
          'incident_id': 'INC-PROF-1', 'user_id': 'usr_rep_1', 'display_name': 'Reinathan Ezkhiel',
          'avatar_color': '#1D4ED8', 'joined_at': '2026-10-05T08:00:00Z', 'reporter_phone': '+62 811-7998-790',
          'request_ticket_count': 7, 'volunteering_done_count': 4,
        }), 200);
      }
      return http.Response('{}', 404);
    });
    final api = ApiClient(client: mockClient, baseUrl: 'http://127.0.0.1:8000');
    addTearDown(api.dispose);

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomeTicketDetailDialog(
      entry: HomeTicketEntry(incident: buildIncident()), userRole: 'volunteer',
      currentUserId: 'usr_vol_2', authorizationHeader: 'Bearer tok_vol', api: api,
      onStartCall: (mode, targetId) async { startedCalls.add((mode, targetId)); return false; },
    ))));
    await tester.pumpAndSettle();

    final callFinder = find.byKey(const Key('ticket_detail_call_btn'));
    final seeProfileFinder = find.byKey(const Key('ticket_detail_see_profile_btn'));
    final aiNotesFinder = find.text('AI Notes');

    expect(callFinder, findsOneWidget);
    expect(seeProfileFinder, findsOneWidget);
    expect(find.descendant(of: callFinder, matching: find.byIcon(Icons.phone_rounded)), findsOneWidget);
    expect(find.descendant(of: seeProfileFinder, matching: find.byIcon(Icons.person_rounded)), findsOneWidget);
    expect(tester.getTopLeft(callFinder).dy, lessThan(tester.getTopLeft(seeProfileFinder).dy));
    expect(tester.getBottomLeft(seeProfileFinder).dy, lessThan(tester.getTopLeft(aiNotesFinder).dy));
    expect(tester.getSize(callFinder).height, greaterThanOrEqualTo(44.0));
    expect(tester.getSize(seeProfileFinder).height, greaterThanOrEqualTo(44.0));

    final callText = tester.widget<Text>(find.descendant(of: callFinder, matching: find.text('Call')));
    expect(callText.style?.color, AppTokens.royalBlueAccent);
    final callBox = tester.widget<AnimatedContainer>(find.descendant(of: callFinder, matching: find.byType(AnimatedContainer)));
    final callDeco = callBox.decoration! as BoxDecoration;
    expect(callDeco.color, Colors.white);
    expect(callDeco.border, isNull);
    expect(callDeco.boxShadow, isNotEmpty);

    await tester.tap(callFinder);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ticket_detail_voice_call_btn')), findsOneWidget);
    expect(find.byKey(const Key('ticket_detail_video_call_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('ticket_detail_voice_call_btn')));
    await tester.pumpAndSettle();
    expect(startedCalls, [(CallMediaMode.voice, 'usr_rep_1')]);

    // Stationary primary box: identical RenderObject AND identical Size before & after tapping See Profile
    final primaryBoxFinder = find.byKey(const Key('ticket_detail_primary_box'));
    final primaryBoxBefore = tester.renderObject(primaryBoxFinder);
    final primarySizeBefore = tester.getSize(primaryBoxFinder);
    await tester.tap(seeProfileFinder);
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.renderObject(primaryBoxFinder), same(primaryBoxBefore));
    await tester.pumpAndSettle();
    expect(tester.getSize(primaryBoxFinder), primarySizeBefore);

    expect(find.byKey(const Key('ticket_detail_profile_view')), findsOneWidget);
    expect(find.byKey(const Key('ticket_detail_event_view')), findsNothing);
    expect(find.text('Joined in Oktober 2026'), findsOneWidget);
    expect(find.text('Event Reported'), findsOneWidget);
    expect(find.text('Volunteering Done'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('ticket_detail_profile_view')), matching: find.textContaining(':')), findsNothing);
    expect(find.byKey(const Key('ticket_profile_stats_divider')), findsNothing);
    expect(find.byKey(const Key('ticket_detail_profile_close_btn')), findsNothing);
    expect(find.descendant(of: find.byKey(const Key('ticket_profile_stats_group')), matching: find.byWidgetPredicate((w) => w is Container && w.decoration != null)), findsNothing);
    expect(tester.widget<Icon>(find.byIcon(Icons.campaign_rounded)).size, 24.0);
    expect(tester.widget<Icon>(find.byIcon(Icons.volunteer_activism_rounded)).size, 20.0);
    expect(find.descendant(of: find.byKey(const Key('ticket_detail_profile_view')), matching: find.byType(CommensysAvatar)), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('ticket_profile_request_count'))).data, '7');
    expect(tester.widget<Text>(find.byKey(const Key('ticket_profile_volunteering_count'))).data, '4');

    final backFinder = find.byKey(const Key('ticket_detail_profile_back_btn'));
    final backBtn = tester.widget<IconButton>(backFinder);
    expect(backBtn.style?.backgroundColor?.resolve({}), Colors.transparent);
    expect(backBtn.style?.side?.resolve({}), BorderSide.none);
    expect(backBtn.style?.shape?.resolve({}), isA<RoundedRectangleBorder>());
    expect(tester.getCenter(backFinder).dx, greaterThan(tester.getCenter(find.text('Reinathan Ezkhiel')).dx));

    await tester.tap(backFinder);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ticket_detail_event_view')), findsOneWidget);
    expect(find.byKey(const Key('ticket_detail_profile_view')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
