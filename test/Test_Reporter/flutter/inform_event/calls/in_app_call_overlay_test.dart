import 'dart:async';
import 'dart:convert';

import 'package:commencys/models/incident.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/calls/call_models.dart';
import 'package:commencys/services/calls/call_rtc_engine_stub.dart';
import 'package:commencys/services/calls/call_signaling_controller.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:commencys/widgets/auth/widgets/commensys_canvas_backdrop.dart';
import 'package:commencys/widgets/calls/call_overlay_host.dart';
import 'package:commencys/widgets/calls/call_page_exit_item.dart';
import 'package:commencys/widgets/calls/call_system_notification_banner.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_dialog.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeCoordSocket extends CoordinationSocket {
  final StreamController<Map<String, dynamic>> _ctrl = StreamController<Map<String, dynamic>>.broadcast();
  _FakeCoordSocket() : super(url: 'ws://127.0.0.1:8000/ws/alerts');
  @override
  Stream<Map<String, dynamic>> get messages => _ctrl.stream;
  void emit(Map<String, dynamic> frame) => _ctrl.add(frame);
  @override
  Future<void> dispose() async => _ctrl.close();
}

class _RecordingCallRtcEngine extends StubCallRtcEngine {
  int incomingRingtoneStarts = 0;
  int backgroundAlertShows = 0;
  int backgroundAlertClears = 0;
  String? lastAlertCaller;
  String? lastAlertEvent;
  CallMediaMode? lastAlertMode;

  @override
  void startIncomingRingtone() {
    incomingRingtoneStarts += 1;
  }

  @override
  Future<void> showBackgroundIncomingAlert({
    required String callerName, required CallMediaMode mediaMode,
    required String eventTitle, required String payloadJson, VoidCallback? onNotificationClick,
  }) async {
    backgroundAlertShows += 1;
    lastAlertCaller = callerName;
    lastAlertMode = mediaMode;
    lastAlertEvent = eventTitle;
  }

  @override
  Future<void> clearBackgroundIncomingAlert() async {
    backgroundAlertClears += 1;
  }
}

void main() {
  testWidgets('CallOverlayHost renders Commensys-themed incoming & active voice/video call overlays & toggles', (tester) async {
    final sentSignals = <Map<String, dynamic>>[];
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((req) async {
      if (req.url.path == '/api/calls/ice-config') return http.Response(jsonEncode({'iceServers': [{'urls': 'stun:stun.l.google.com:19302'}]}), 200);
      if (req.url.path == '/api/calls/signals' && req.method == 'GET') return http.Response(jsonEncode({'signals': []}), 200);
      if (req.url.path == '/api/calls/signals' && req.method == 'DELETE') return http.Response(jsonEncode({'ok': true}), 200);
      if (req.url.path.endsWith('/signal')) {
        sentSignals.add(Map<String, dynamic>.from(jsonDecode(req.body) as Map));
        return http.Response(jsonEncode({'ok': true, 'delivered': true}), 201);
      }
      return http.Response('{}', 404);
    }));
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = const AuthSession(userId: 'usr_vol_2', username: 'vol2', displayName: 'Relawan Dua', role: 'volunteer', roleOrDefault: 'volunteer', verified: true, accessToken: 'tok_v');
    final sock = _FakeCoordSocket();
    final calls = CallSignalingController(api: api, authSession: auth, rtc: StubCallRtcEngine());
    calls.attachRealtime(socket: sock, enablePolling: false);
    addTearDown(() { calls.dispose(); sock.dispose(); api.dispose(); });

    await tester.pumpWidget(MaterialApp(
      home: CallOverlayHost(
        calls: calls,
        child: const Scaffold(body: Center(child: Text('Home Stage'))),
      ),
    ));
    await tester.pumpAndSettle();

    // Emit incoming video call offer over WebSocket
    sock.emit({
      'type': 'call.signal',
      'target_user_id': 'usr_vol_2',
      'packet': {
        'call_id': 'call_inc_1', 'event_id': 'INC-1', 'from_user_id': 'usr_rep_1', 'to_user_id': 'usr_vol_2',
        'signal_type': 'offer', 'media_type': 'video', 'payload': {'sdp': {'type': 'offer', 'sdp': 'v=0'}},
        'created_at_ms': 1001, 'caller_name': 'REINATHAN EZKIEL', 'event_title': 'Posko Banjir',
      },
    });
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('incoming_call_overlay')), findsOneWidget);
    expect(find.byType(CommensysCanvasBackdrop), findsOneWidget);
    expect(find.text('Reinathan Ezkiel'), findsOneWidget);
    final inMat = tester.widget<Material>(find.byKey(const Key('incoming_call_overlay')));
    expect(inMat.color, Colors.transparent);
    expect(find.byKey(const Key('incoming_video_blur_backdrop')), findsOneWidget);

    // Accept call -> ActiveCallOverlay with Mute, Camera, Flip, Speaker, Hangup (>= 48px)
    await tester.tap(find.byKey(const Key('incoming_call_accept_btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('active_call_overlay')), findsOneWidget);
    expect(sentSignals.any((s) => s['signalType'] == 'answer'), isTrue);
    expect(tester.getSize(find.byKey(const Key('call_ctrl_hangup_btn'))).width, greaterThanOrEqualTo(48.0));

    // Toggle Mic Mute & Video Camera
    await tester.tap(find.byKey(const Key('call_ctrl_mute_btn')));
    await tester.pump();
    expect(calls.rtc.isMuted, isTrue);

    await tester.tap(find.byKey(const Key('call_ctrl_cam_btn')));
    await tester.pump();
    expect(calls.rtc.isCamEnabled, isFalse);
    expect(sentSignals.any((s) => s['signalType'] == 'cam_state'), isTrue);

    // End call -> dispatches hangup signal & closes overlay cleanly
    await tester.tap(find.byKey(const Key('call_ctrl_hangup_btn')));
    await tester.pumpAndSettle();
    expect(sentSignals.any((s) => s['signalType'] == 'hangup'), isTrue);
    expect(find.byKey(const Key('active_call_overlay')), findsNothing);
    expect(calls.phase, CallPhase.idle);
  });

  testWidgets('Voice Call shows only frameless icon-only Mic, Speaker, Hangup (no camera/labels/header box) & CallPageExitItem slides page elements out left/right for both sides', (tester) async {
    final sentSignals = <Map<String, dynamic>>[];
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((req) async {
      if (req.url.path == '/api/calls/ice-config') return http.Response(jsonEncode({'iceServers': [{'urls': 'stun:stun.l.google.com:19302'}]}), 200);
      if (req.url.path == '/api/calls/signals') return http.Response(jsonEncode({'signals': [], 'ok': true}), 200);
      if (req.url.path.endsWith('/signal')) {
        sentSignals.add(Map<String, dynamic>.from(jsonDecode(req.body) as Map));
        return http.Response(jsonEncode({'ok': true, 'delivered': true}), 200);
      }
      return http.Response('{}', 404);
    }));
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = const AuthSession(userId: 'usr_wahib', username: 'wahibjosh', displayName: 'Wahib Josh', role: 'reporter', roleOrDefault: 'reporter', verified: true, accessToken: 'tok_w');
    final calls = CallSignalingController(api: api, authSession: auth, rtc: StubCallRtcEngine());
    calls.attachRealtime(enablePolling: false);
    addTearDown(() { calls.dispose(); api.dispose(); });

    await tester.pumpWidget(MaterialApp(
      home: CallOverlayHost(
        calls: calls,
        child: const Scaffold(
          body: Column(
            children: [
              CallPageExitItem(key: Key('exit_left_item'), direction: CallExitDirection.left, order: 0, child: Text('Left Card')),
              CallPageExitItem(key: Key('exit_right_item'), direction: CallExitDirection.right, order: 1, child: Text('Right Card')),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // Start outgoing VOICE call
    final started = await calls.startOutgoingCall(
      eventId: 'INC-VOICE-1', targetUserId: 'usr_reina', targetName: 'Hendra Wijaya',
      eventTitle: 'Dahan Pohon Menjuntai', mediaMode: CallMediaMode.voice,
    );
    expect(started, isTrue);
    await tester.pumpAndSettle();

    // Page elements slide symmetrically left & right and fade out
    final leftSlide = tester.widget<AnimatedSlide>(find.descendant(of: find.byKey(const Key('exit_left_item')), matching: find.byType(AnimatedSlide)));
    final rightSlide = tester.widget<AnimatedSlide>(find.descendant(of: find.byKey(const Key('exit_right_item')), matching: find.byType(AnimatedSlide)));
    final leftOp = tester.widget<AnimatedOpacity>(find.descendant(of: find.byKey(const Key('exit_left_item')), matching: find.byType(AnimatedOpacity)));
    expect(leftSlide.offset.dx, lessThan(0));
    expect(rightSlide.offset.dx, greaterThan(0));
    expect(leftOp.opacity, 0.0);

    // Voice Call UI: ONLY Mic, Speaker, Hangup — zero camera button, zero text labels, zero top header box, pulsing avatar & animated status dots
    expect(find.byKey(const Key('active_call_overlay')), findsOneWidget);
    expect(find.byKey(const Key('call_voice_avatar_pulse')), findsOneWidget);
    expect(find.byKey(const Key('call_voice_status_text')), findsOneWidget);
    expect(find.text('Dahan Pohon Menjuntai'), findsOneWidget);
    expect(find.byKey(const Key('call_ctrl_mute_btn')), findsOneWidget);
    expect(find.byKey(const Key('call_ctrl_speaker_btn')), findsOneWidget);
    expect(find.byKey(const Key('call_ctrl_hangup_btn')), findsOneWidget);
    expect(find.byKey(const Key('call_ctrl_cam_btn')), findsNothing);
    expect(find.byKey(const Key('call_ctrl_flip_btn')), findsNothing);
    expect(find.text('Mic'), findsNothing);
    expect(find.text('Speaker'), findsNothing);
    expect(find.text('Tutup'), findsNothing);
    expect(find.text('Video Off'), findsNothing);
    expect(find.textContaining('Hendra Wijaya •'), findsNothing);

    // Real Mic & Speaker toggle + Hangup restore page elements cleanly
    await tester.tap(find.byKey(const Key('call_ctrl_mute_btn')));
    await tester.pump();
    expect(calls.rtc.isMuted, isTrue);

    await tester.tap(find.byKey(const Key('call_ctrl_speaker_btn')));
    await tester.pump();
    expect(calls.rtc.isSpeakerOn, isFalse);

    await tester.tap(find.byKey(const Key('call_ctrl_hangup_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('active_call_overlay')), findsNothing);
    final restoredOp = tester.widget<AnimatedOpacity>(find.descendant(of: find.byKey(const Key('exit_left_item')), matching: find.byType(AnimatedOpacity)));
    expect(restoredOp.opacity, 1.0);
  });

  testWidgets('Incoming in-app call ALWAYS triggers OS mobile notification + ringtone and renders heads-up banner with Terima/Tolak on home screen', (tester) async {
    final sentSignals = <Map<String, dynamic>>[];
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((req) async {
      if (req.url.path == '/api/calls/ice-config') return http.Response(jsonEncode({'iceServers': [{'urls': 'stun:stun.l.google.com:19302'}]}), 200);
      if (req.url.path == '/api/calls/signals') return http.Response(jsonEncode({'signals': [], 'ok': true}), 200);
      if (req.url.path.endsWith('/signal')) {
        sentSignals.add(Map<String, dynamic>.from(jsonDecode(req.body) as Map));
        return http.Response(jsonEncode({'ok': true, 'delivered': true}), 200);
      }
      return http.Response('{}', 404);
    }));
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = const AuthSession(userId: 'usr_reinathan', username: 'reinathan', displayName: 'Reinathan Ezkhiel', role: 'volunteer', roleOrDefault: 'volunteer', verified: true, accessToken: 'tok_r');
    final sock = _FakeCoordSocket();
    final spyRtc = _RecordingCallRtcEngine();
    final calls = CallSignalingController(api: api, authSession: auth, rtc: spyRtc);
    calls.attachRealtime(socket: sock, enablePolling: false);
    addTearDown(() { calls.dispose(); sock.dispose(); api.dispose(); });

    await tester.pumpWidget(MaterialApp(
      home: CallOverlayHost(
        calls: calls,
        preferHeadsUpIncoming: true,
        child: const Scaffold(body: Center(child: Text('Mobile Home Screen'))),
      ),
    ));
    await tester.pumpAndSettle();

    sock.emit({
      'type': 'call.signal',
      'target_user_id': 'usr_reinathan',
      'packet': {
        'call_id': 'call_os_notif_1', 'event_id': 'LAI1904HE', 'from_user_id': 'usr_wahibjosh', 'to_user_id': 'usr_reinathan',
        'signal_type': 'offer', 'media_type': 'voice', 'payload': {'sdp': {'type': 'offer', 'sdp': 'v=0'}},
        'created_at_ms': 2002, 'caller_name': 'Wahib Josh', 'event_title': 'Dahan Pohon Menjuntai',
      },
    });
    await tester.pumpAndSettle();

    expect(spyRtc.incomingRingtoneStarts, 1);
    expect(spyRtc.backgroundAlertShows, 1);
    expect(spyRtc.lastAlertCaller, 'Wahib Josh');
    expect(spyRtc.lastAlertMode, CallMediaMode.voice);
    expect(spyRtc.lastAlertEvent, 'Dahan Pohon Menjuntai');
    expect(find.byKey(const Key('call_os_notification_banner')), findsOneWidget);
    expect(find.byKey(const Key('call_os_notif_shield_circle')), findsOneWidget);
    expect(find.byKey(const Key('call_os_notif_caller_avatar')), findsOneWidget);
    expect(find.byKey(const Key('call_os_notif_ring_nudge')), findsOneWidget);
    expect(find.text('Wahib Josh'), findsOneWidget);
    expect(find.text('Voice Call'), findsOneWidget);
    expect(find.text('Dahan Pohon Menjuntai'), findsOneWidget);
    expect(find.text('Berdering'), findsNothing);
    expect(find.textContaining('Commensys •'), findsNothing);

    final surface = tester.widget<Container>(find.byKey(const Key('call_os_notif_surface')));
    final surfaceDeco = surface.decoration! as BoxDecoration;
    expect(surfaceDeco.border, isNull);
    expect(surfaceDeco.color!.a, lessThan(1.0));

    final declineMat = tester.widget<Material>(
      find.ancestor(of: find.byKey(const Key('call_os_notif_decline_btn')), matching: find.byType(Material)).first,
    );
    final acceptMat = tester.widget<Material>(
      find.ancestor(of: find.byKey(const Key('call_os_notif_accept_btn')), matching: find.byType(Material)).first,
    );
    expect(declineMat.color, AppTokens.p1Fill);
    expect(acceptMat.color, AppTokens.royalBlueAccent);

    expect(find.byKey(const Key('call_os_notif_accept_btn')), findsOneWidget);
    expect(find.byKey(const Key('call_os_notif_decline_btn')), findsOneWidget);

    await tester.tap(find.byKey(const Key('call_os_notif_accept_btn')));
    await tester.pumpAndSettle();

    expect(spyRtc.backgroundAlertClears, greaterThanOrEqualTo(1));
    expect(find.byKey(const Key('active_call_overlay')), findsOneWidget);
    expect(sentSignals.any((s) => s['signalType'] == 'answer'), isTrue);

    await tester.tap(find.byKey(const Key('call_ctrl_hangup_btn')));
    await tester.pumpAndSettle();
    expect(calls.phase, CallPhase.idle);

    // Verify periodic upward nudge shifts the stacked emblem upward during ringing
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CallSystemNotificationBanner(
          session: const CallSessionInfo(
            callId: 'c_nudge', eventId: 'E1', peerUserId: 'usr_w', peerName: 'Wahib Josh',
            eventTitle: 'Dahan Pohon Menjuntai', mediaMode: CallMediaMode.video, isIncoming: true,
          ),
          onAccept: () {},
          onDecline: () {},
          animateInTests: true,
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    final nudged = tester.widget<Transform>(find.byKey(const Key('call_os_notif_ring_nudge')));
    expect(nudged.transform.getTranslation().y, lessThan(0.0));
    expect(find.text('Video Call'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('Event-driven call: active event allows calling Reporter & Volunteers with slide-right smaller uniform blue circles; self-profile hides Call & See Profile; resolved disables Call', (tester) async {
    final startedCalls = <(CallMediaMode, String)>[];
    final openTicket = Incident.fromMap({
      'id': 'INC-OUT-1', 'title': 'Evakuasi', 'description': 'Uji guard panggilan', 'category': 'medical',
      'urgency': 'P2', 'status': 'accepted', 'reporter_ref': 'usr_rep_1', 'reporter_name': 'Pelapor',
      'accepted_volunteer_ids': ['usr_vol_1'], 'latitude': -6.2, 'longitude': 106.8, 'created_at': '2026-11-20T04:00:00Z',
    });

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomeTicketDetailDialog(
      entry: HomeTicketEntry(incident: openTicket), userRole: 'volunteer', currentUserId: 'usr_outsider',
      onStartCall: (m, tid) async { startedCalls.add((m, tid)); return false; },
    ))));
    await tester.pumpAndSettle();

    // Active event: viewer CAN call Reporter, and tapping Call slides 2 smaller uniform-blue circles to the RIGHT (zero overlap)
    final repCallBtn = find.byKey(const Key('ticket_detail_call_btn'));
    final repCallOp = tester.widget<Opacity>(find.descendant(of: repCallBtn, matching: find.byType(Opacity)));
    expect(repCallOp.opacity, 1.0);
    await tester.tap(repCallBtn);
    await tester.pumpAndSettle();
    final voiceBtn = find.byKey(const Key('ticket_detail_voice_call_btn'));
    final videoBtn = find.byKey(const Key('ticket_detail_video_call_btn'));
    expect(repCallBtn, findsOneWidget);
    expect(voiceBtn, findsOneWidget);
    expect(videoBtn, findsOneWidget);
    expect(tester.getRect(voiceBtn).left, greaterThanOrEqualTo(tester.getRect(repCallBtn).right));
    expect(tester.getRect(videoBtn).left, greaterThanOrEqualTo(tester.getRect(voiceBtn).right));
    final voiceCircle = tester.widget<Container>(find.descendant(of: voiceBtn, matching: find.byType(Container)));
    final videoCircle = tester.widget<Container>(find.descendant(of: videoBtn, matching: find.byType(Container)));
    expect((voiceCircle.decoration! as BoxDecoration).color, AppTokens.royalBlueAccent);
    expect((videoCircle.decoration! as BoxDecoration).color, AppTokens.royalBlueAccent);
    expect(tester.getSize(find.descendant(of: voiceBtn, matching: find.byType(Container))).width, lessThanOrEqualTo(36.0));

    // Active event: viewer tapping an active Volunteer chip CAN call that volunteer directly
    await tester.ensureVisible(find.byKey(const Key('volunteer_chip_usr_vol_1')));
    await tester.tap(find.byKey(const Key('volunteer_chip_usr_vol_1')));
    await tester.pumpAndSettle();
    final volBtn = find.byKey(const Key('volunteer_profile_call_btn'));
    final volOp = tester.widget<Opacity>(find.descendant(of: volBtn, matching: find.byType(Opacity)));
    expect(volOp.opacity, 1.0);
    await tester.tap(volBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ticket_detail_voice_call_btn')));
    await tester.pumpAndSettle();
    expect(startedCalls, [(CallMediaMode.voice, 'usr_vol_1')]);

    // Self-profile UX: viewing OWN event hides BOTH Call & See Profile (and no Ambil self-assign)
    await tester.pumpWidget(MaterialApp(key: const ValueKey('self_event_app'), home: Scaffold(body: HomeTicketDetailDialog(
      key: const ValueKey('self_event_dialog'), entry: HomeTicketEntry(incident: openTicket), userRole: 'reporter', currentUserId: 'usr_rep_1',
    ))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ticket_detail_call_btn')), findsNothing);
    expect(find.byKey(const Key('ticket_detail_see_profile_btn')), findsNothing);
    expect(find.byKey(const Key('home_ticket_detail_take_btn')), findsNothing);

    // Self-profile UX: viewing OWN volunteer chip hides Call inside volunteer profile
    await tester.pumpWidget(MaterialApp(key: const ValueKey('self_vol_app'), home: Scaffold(body: HomeTicketDetailDialog(
      key: const ValueKey('self_vol_dialog'), entry: HomeTicketEntry(incident: openTicket), userRole: 'volunteer', currentUserId: 'usr_vol_1',
    ))));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('volunteer_chip_usr_vol_1')));
    await tester.tap(find.byKey(const Key('volunteer_chip_usr_vol_1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('volunteer_profile_call_btn')), findsNothing);

    // Resolved event disables Call button even for participants
    final resolved = openTicket.copyWith(status: 'resolved', acceptedVolunteers: const ['usr_outsider']);
    await tester.pumpWidget(MaterialApp(key: const ValueKey('resolved_app'), home: Scaffold(body: HomeTicketDetailDialog(
      key: const ValueKey('resolved_dialog'), entry: HomeTicketEntry(incident: resolved), userRole: 'volunteer', currentUserId: 'usr_outsider',
    ))));
    await tester.pumpAndSettle();
    final resOp = tester.widget<Opacity>(find.descendant(of: find.byKey(const Key('ticket_detail_call_btn')), matching: find.byType(Opacity)));
    expect(resOp.opacity, lessThan(0.6));
  });
}
