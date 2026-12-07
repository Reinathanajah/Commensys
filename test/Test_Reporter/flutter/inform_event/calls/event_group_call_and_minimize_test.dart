import 'dart:convert';

import 'package:commencys/models/incident.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/calls/call_models.dart';
import 'package:commencys/services/calls/call_rtc_engine_stub.dart';
import 'package:commencys/services/calls/call_signaling_controller.dart';
import 'package:commencys/widgets/calls/call_overlay_host.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_dialog.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('Event Group Call: 4-per-frame Zoom pagination, Add Buffer (zero admin/self), Minimize PiP, & Dimmed Event Call Guard', (tester) async {
    final addedTargets = <String>[];
    String? leftGroupId;
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        final path = req.url.path;
        if (path == '/api/calls/ice-config') {
          return http.Response(jsonEncode({'iceServers': [{'urls': 'stun:stun.l.google.com:19302'}]}), 200);
        }
        if (path == '/api/incidents/EV-GRP-01/participants') {
          return http.Response(jsonEncode({
            'event_id': 'EV-GRP-01',
            'status': 'accepted',
            'active': true,
            'reporter': {'user_id': 'usr_rep_1', 'display_name': 'Rani Pelapor', 'role': 'reporter', 'is_online': true},
            'volunteers': [
              {'user_id': 'usr_v1', 'display_name': 'Andi Relawan', 'role': 'volunteer', 'is_online': true},
              {'user_id': 'usr_v2', 'display_name': 'Budi Relawan', 'role': 'volunteer', 'is_online': true},
              {'user_id': 'usr_v3', 'display_name': 'Citra Relawan', 'role': 'volunteer', 'is_online': true},
              {'user_id': 'usr_v4', 'display_name': 'Dedi Relawan', 'role': 'volunteer', 'is_online': true},
              {'user_id': 'usr_v5', 'display_name': 'Eka Relawan', 'role': 'volunteer', 'is_online': true},
              {'user_id': 'usr_adm_1', 'display_name': 'Commenmin', 'role': 'admin', 'is_online': true},
            ],
            'accepted_volunteer_ids': ['usr_v1', 'usr_v2', 'usr_v3', 'usr_v4', 'usr_v5'],
          }), 200);
        }
        if (path == '/api/events/EV-GRP-01/calls/group/add' && req.method == 'POST') {
          final body = Map<String, dynamic>.from(jsonDecode(req.body) as Map);
          final targetUserId = body['targetUserId']?.toString() ?? '';
          final callId = body['callId']?.toString() ?? 'c1';
          addedTargets.add(targetUserId);
          final gid = callId.startsWith('evgrp_') ? callId : 'evgrp_$callId';
          return http.Response(jsonEncode({
            'ok': true,
            'groupSessionId': gid,
            'roomName': 'commensys-ev-$gid',
            'mediaType': body['mediaType'] ?? 'video',
            'transportMode': 'livekit',
            'roster': [
              {'userId': 'usr_v1', 'displayName': 'Andi Relawan', 'state': 'active'},
              {'userId': 'usr_v2', 'displayName': 'Budi Relawan', 'state': 'active'},
              {'userId': 'usr_v3', 'displayName': 'Citra Relawan', 'state': 'active'},
              {'userId': 'usr_v4', 'displayName': 'Dedi Relawan', 'state': 'active'},
              {'userId': targetUserId, 'displayName': 'Eka Relawan', 'state': 'ringing'},
            ],
            'livekit': {'configured': true, 'url': 'wss://lk.test', 'token': 'tok-1', 'roomName': 'commensys-ev-$gid'},
          }), 200);
        }
        if (path == '/api/events/EV-GRP-01/calls/group/leave' && req.method == 'POST') {
          final body = Map<String, dynamic>.from(jsonDecode(req.body) as Map);
          leftGroupId = body['groupSessionId']?.toString();
          return http.Response(jsonEncode({'ok': true, 'groupEnded': false, 'remainingCount': 4}), 200);
        }
        if (path.endsWith('/signal') && req.method == 'POST') {
          final body = Map<String, dynamic>.from(jsonDecode(req.body) as Map);
          return http.Response(jsonEncode({'ok': true, 'delivered': true, 'callId': body['callId']}), 200);
        }
        if (path == '/api/calls/signals') {
          return http.Response(jsonEncode({'ok': true, 'signals': []}), 200);
        }
        return http.Response('{}', 200);
      }),
    );
    addTearDown(api.dispose);
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = const AuthSession(
        accessToken: 'tok-v1',
        userId: 'usr_v1',
        username: 'andi',
        displayName: 'Andi Relawan',
        role: 'volunteer',
        roleOrDefault: 'volunteer',
        verified: true,
      );
    final rtc = StubCallRtcEngine();
    final calls = CallSignalingController(api: api, authSession: auth, rtc: rtc)..attachRealtime(enablePolling: false);
    addTearDown(calls.dispose);

    final inc = Incident(
      id: 'EV-GRP-01',
      title: 'Evakuasi Banjir',
      description: 'Koordinasi relawan',
      category: 'facility',
      urgency: 'P2',
      status: 'accepted',
      latitude: -6.365,
      longitude: 106.824,
      locationName: 'Depok',
      createdAt: DateTime.utc(2026, 11, 28, 6),
      reporterName: 'Rani Pelapor',
      reporterRef: 'usr_rep_1',
      acceptedBy: 'usr_v2',
      acceptedVolunteers: const ['usr_v1', 'usr_v2', 'usr_v3', 'usr_v4', 'usr_v5'],
    );

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: CallOverlayHost(
          calls: calls,
          child: Scaffold(
            body: HomeTicketDetailDialog(
              entry: HomeTicketEntry(incident: inc),
              userRole: 'volunteer',
              currentUserId: 'usr_v1',
              api: api,
              authSession: auth,
              calls: calls,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // Guard: Self-call & Admin-call blocked inside CallSignalingController
    expect(
      await calls.startOutgoingCall(eventId: inc.id, targetUserId: 'usr_v1', targetName: 'Andi', eventTitle: inc.title, mediaMode: CallMediaMode.video),
      isFalse,
    );
    expect(
      await calls.startOutgoingCall(eventId: inc.id, targetUserId: 'usr_adm_1', targetName: 'Commenmin', eventTitle: inc.title, mediaMode: CallMediaMode.video),
      isFalse,
    );

    // Start valid outgoing Video Call to Budi (usr_v2)
    final started = await calls.startOutgoingCall(
      eventId: inc.id,
      targetUserId: 'usr_v2',
      targetName: 'Budi Relawan',
      eventTitle: inc.title,
      mediaMode: CallMediaMode.video,
    );
    expect(started, isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    // Active overlay shows frameless Minimize right beside "+" Add Participant at top-right (zero footer flip button)
    expect(find.byKey(const Key('call_minimize_btn')), findsOneWidget);
    expect(find.byKey(const Key('call_add_participant_btn')), findsOneWidget);
    expect(find.byKey(const Key('call_ctrl_flip_btn')), findsNothing);
    final minRect = tester.getRect(find.byKey(const Key('call_minimize_btn')));
    final addRect = tester.getRect(find.byKey(const Key('call_add_participant_btn')));
    expect(minRect.right, lessThanOrEqualTo(addRect.left + 1.0));
    expect((minRect.top - addRect.top).abs(), lessThanOrEqualTo(2.0));
    expect(minRect.left, greaterThan(200.0));

    // Tap "+" -> Borderless "Tambah Peserta" modal with left chevron, Pelapor/Relawan labels, green online dot, max 5 rows
    await tester.tap(find.byKey(const Key('call_add_participant_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('call_add_participant_sheet')), findsOneWidget);
    final card = tester.widget<Container>(find.byKey(const Key('call_add_participant_card')));
    expect((card.decoration! as BoxDecoration).border, isNull);
    expect(find.text('Tambah Peserta'), findsOneWidget);
    expect(find.text('Tambah Peserta Event'), findsNothing);
    expect(find.textContaining('Mode aktif:'), findsNothing);
    expect(find.textContaining('Relawan Event'), findsNothing);
    expect(find.textContaining('Online'), findsNothing);
    expect(find.text('Pelapor'), findsOneWidget);
    expect(find.text('Relawan'), findsWidgets);
    expect(find.byKey(const Key('call_add_online_dot_usr_v2')), findsOneWidget);
    expect(find.byKey(const Key('call_add_user_btn_usr_adm_1')), findsNothing);
    expect(find.byKey(const Key('call_add_user_btn_usr_v1')), findsNothing);
    final scrollBox = tester.widget<ConstrainedBox>(find.byKey(const Key('call_add_participant_scroll_box')));
    expect(scrollBox.constraints.maxHeight, lessThanOrEqualTo(324.0));
    final budiBtn = tester.widget<ElevatedButton>(find.byKey(const Key('call_add_user_btn_usr_v2')));
    expect(budiBtn.onPressed, isNull);

    // Tap "Tambah" on Eka (usr_v5) -> promotes to 5-person Event Group Video Call!
    await tester.ensureVisible(find.byKey(const Key('call_add_user_btn_usr_v5')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('call_add_user_btn_usr_v5')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(addedTargets, contains('usr_v5'));

    // Close buffer sheet via left chevron -> Zoom 4-per-frame stage with 3-line frameless header & bottom boxless arrows!
    await tester.tap(find.byKey(const Key('call_add_participant_close_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('call_group_stage')), findsOneWidget);
    expect(find.byKey(const Key('call_group_page_indicator')), findsNothing);
    expect(find.textContaining('Halaman 1 / 2'), findsNothing);
    expect(find.textContaining('Grup Event'), findsNothing);
    final modeText = tester.widget<Text>(find.byKey(const Key('call_group_header_mode_count')));
    final titleText = tester.widget<Text>(find.byKey(const Key('call_group_header_event_title')));
    final durText = tester.widget<Text>(find.byKey(const Key('call_group_header_duration')));
    expect(modeText.data, 'Video Call (5)');
    expect(modeText.style?.fontWeight, FontWeight.w400);
    expect(titleText.data, 'Evakuasi Banjir');
    expect(titleText.style?.fontWeight, FontWeight.w700);
    expect(durText.style?.fontWeight, FontWeight.w400);
    expect(find.byKey(const Key('call_group_local_flip_btn')), findsOneWidget);

    // Page 1 shows 4 tiles; Bottom arrows sit above footer with Left dimmed/disabled & Right enabled
    expect(find.byKey(const Key('call_group_tile_usr_v1')), findsOneWidget);
    expect(find.byKey(const Key('call_group_tile_usr_v4')), findsOneWidget);
    final bottomNavRect = tester.getRect(find.byKey(const Key('call_group_bottom_nav')));
    final footerRect = tester.getRect(find.byKey(const Key('call_controls_bar')));
    expect(bottomNavRect.bottom, lessThanOrEqualTo(footerRect.top + 2.0));
    final prevPage1 = tester.widget<InkWell>(find.byKey(const Key('call_group_prev_page_btn')));
    final nextPage1 = tester.widget<InkWell>(find.byKey(const Key('call_group_next_page_btn')));
    expect(prevPage1.onTap, isNull);
    expect(nextPage1.onTap, isNotNull);

    // Tap Right arrow -> slides to Page 2 showing 5th tile; Right arrow now dimmed/disabled
    await tester.tap(find.byKey(const Key('call_group_next_page_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('call_group_tile_usr_v5')), findsOneWidget);
    final prevPage2 = tester.widget<InkWell>(find.byKey(const Key('call_group_prev_page_btn')));
    final nextPage2 = tester.widget<InkWell>(find.byKey(const Key('call_group_next_page_btn')));
    expect(prevPage2.onTap, isNotNull);
    expect(nextPage2.onTap, isNull);

    // Tap Minimize -> Top-Right Minimized Video PiP: ZERO "Grup (x)", 3 footer buttons (Mic, Cam, Hangup), boxless top-right Expand icon
    await tester.tap(find.byKey(const Key('call_minimize_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('minimized_call_floating_box')), findsOneWidget);
    expect(find.textContaining('Grup ('), findsNothing);
    expect(find.byKey(const Key('minimized_call_mute_btn')), findsOneWidget);
    expect(find.byKey(const Key('minimized_call_cam_btn')), findsOneWidget);
    expect(find.byKey(const Key('minimized_call_hangup_btn')), findsOneWidget);
    final boxRect = tester.getRect(find.byKey(const Key('minimized_call_floating_box')));
    final expandRect = tester.getRect(find.byKey(const Key('minimized_call_expand_btn')));
    expect(expandRect.top, lessThanOrEqualTo(boxRect.top + 8.0));
    expect(expandRect.right, greaterThanOrEqualTo(boxRect.right - 8.0));
    expect(rtc.isCamEnabled, isTrue);
    await tester.tap(find.byKey(const Key('minimized_call_cam_btn')));
    await tester.pump();
    expect(rtc.isCamEnabled, isFalse);

    // Expand back via boxless top-right icon -> full CallGroupStage restores cleanly
    await tester.tap(find.byKey(const Key('minimized_call_expand_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('call_group_stage')), findsOneWidget);

    // Hang up leaves event group cleanly via leaveEventGroupCall
    await tester.tap(find.byKey(const Key('call_ctrl_hangup_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(leftGroupId, isNotNull);
    expect(calls.phase, CallPhase.idle);

    // Start outgoing Voice Call -> Minimize shows strictly 2 footer buttons (Mic + Hangup), ZERO camera button, & boxless top-right expand
    final voiceStarted = await calls.startOutgoingCall(
      eventId: inc.id,
      targetUserId: 'usr_v2',
      targetName: 'Budi Relawan',
      eventTitle: inc.title,
      mediaMode: CallMediaMode.voice,
    );
    expect(voiceStarted, isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const Key('call_minimize_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('minimized_call_floating_box')), findsOneWidget);
    expect(find.byKey(const Key('minimized_call_mute_btn')), findsOneWidget);
    expect(find.byKey(const Key('minimized_call_hangup_btn')), findsOneWidget);
    expect(find.byKey(const Key('minimized_call_cam_btn')), findsNothing);
    expect(find.byKey(const Key('minimized_call_expand_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('minimized_call_hangup_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls.phase, CallPhase.idle);
  });

  testWidgets('Outside-app OngoingBackgroundCallBar renders horizontal dark-navy bar responsive to portrait & landscape (2 Voice / 3 Video, centered name, no middot, spacious height)', (tester) async {
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/calls/ice-config') {
          return http.Response(jsonEncode({'iceServers': [{'urls': 'stun:stun.l.google.com:19302'}]}), 200);
        }
        if (req.url.path == '/api/calls/signals') return http.Response(jsonEncode({'ok': true, 'signals': []}), 200);
        return http.Response(jsonEncode({'ok': true, 'delivered': true}), 200);
      }),
    );
    addTearDown(api.dispose);
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = const AuthSession(
        accessToken: 'tok-v1', userId: 'usr_v1', username: 'andi', displayName: 'Andi Relawan',
        role: 'volunteer', roleOrDefault: 'volunteer', verified: true,
      );
    final rtc = StubCallRtcEngine();
    final calls = CallSignalingController(api: api, authSession: auth, rtc: rtc)..attachRealtime(enablePolling: false);
    addTearDown(calls.dispose);

    Future<void> pumpOutside(Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        MaterialApp(
          home: CallOverlayHost(
            calls: calls,
            isOutsideApp: true,
            child: const Scaffold(body: Center(child: Text('Phone Homescreen'))),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
    }
    addTearDown(tester.view.reset);

    // 1. Voice Call outside app in Portrait (390x844) -> 2 circular buttons, darker navy, >=80px height, centered name, zero middot
    await pumpOutside(const Size(390, 844));
    expect(
      await calls.startOutgoingCall(eventId: 'EV-BG-1', targetUserId: 'usr_v2', targetName: 'Budi Santoso', eventTitle: 'Evakuasi', mediaMode: CallMediaMode.voice),
      isTrue,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('ongoing_background_call_bar')), findsOneWidget);
    expect(find.byKey(const Key('minimized_call_floating_box')), findsNothing);
    expect(find.byKey(const Key('bg_call_bar_mute_btn')), findsOneWidget);
    expect(find.byKey(const Key('bg_call_bar_hangup_btn')), findsOneWidget);
    expect(find.byKey(const Key('bg_call_bar_cam_btn')), findsNothing);
    expect(find.textContaining('·'), findsNothing);
    expect(find.textContaining('•'), findsNothing);
    final barBox = tester.widget<Container>(find.byKey(const Key('ongoing_background_call_bar_box')));
    expect((barBox.decoration! as BoxDecoration).color, const Color(0xFF040B1A));
    expect(tester.getSize(find.byKey(const Key('ongoing_background_call_bar_box'))).height, greaterThanOrEqualTo(80.0));
    final titleTxt = tester.widget<Text>(find.byKey(const Key('bg_call_bar_title')));
    expect(titleTxt.data, 'Budi Santoso');
    expect(titleTxt.textAlign, TextAlign.center);
    await tester.tap(find.byKey(const Key('bg_call_bar_hangup_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // 2. Video Call outside app in Landscape (844x390) -> 3 circular buttons (Mic, Cam, Hangup), responsive & non-cramped
    await pumpOutside(const Size(844, 390));
    expect(
      await calls.startOutgoingCall(eventId: 'EV-BG-2', targetUserId: 'usr_v2', targetName: 'Budi Santoso', eventTitle: 'Evakuasi', mediaMode: CallMediaMode.video),
      isTrue,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('ongoing_background_call_bar')), findsOneWidget);
    expect(find.byKey(const Key('bg_call_bar_mute_btn')), findsOneWidget);
    expect(find.byKey(const Key('bg_call_bar_cam_btn')), findsOneWidget);
    expect(find.byKey(const Key('bg_call_bar_hangup_btn')), findsOneWidget);
    expect(tester.getSize(find.byKey(const Key('ongoing_background_call_bar_box'))).height, greaterThanOrEqualTo(80.0));
    await tester.tap(find.byKey(const Key('bg_call_bar_cam_btn')));
    await tester.pump();
    expect(rtc.isCamEnabled, isFalse);
    await tester.tap(find.byKey(const Key('bg_call_bar_hangup_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls.phase, CallPhase.idle);
  });
}
