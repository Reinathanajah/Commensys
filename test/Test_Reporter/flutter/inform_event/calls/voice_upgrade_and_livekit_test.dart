import 'dart:async';
import 'dart:convert';

import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/calls/call_models.dart';
import 'package:commencys/services/calls/call_rtc_engine_stub.dart';
import 'package:commencys/services/calls/call_signaling_controller.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/calls/call_overlay_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _TestSock extends CoordinationSocket {
  final StreamController<Map<String, dynamic>> _ctrl = StreamController<Map<String, dynamic>>.broadcast();
  _TestSock() : super(url: 'ws://127.0.0.1:8000/ws/alerts');
  @override
  Stream<Map<String, dynamic>> get messages => _ctrl.stream;
  void emit(Map<String, dynamic> frame) => _ctrl.add(frame);
  @override
  Future<void> dispose() async => _ctrl.close();
}

void main() {
  testWidgets('Active voice call supports in-place Voice->Video switch and LiveKit join/leave handover', (tester) async {
    final sentSignals = <Map<String, dynamic>>[];
    final mediaPatches = <Map<String, dynamic>>[];
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/calls/ice-config') {
          return http.Response(jsonEncode({'iceServers': [{'urls': 'stun:stun.l.google.com:19302'}]}), 200);
        }
        if (req.url.path == '/api/calls/signals') {
          return http.Response(jsonEncode({'signals': [], 'ok': true}), 200);
        }
        if (req.url.path.endsWith('/media') && req.method == 'PATCH') {
          mediaPatches.add({'path': req.url.path, 'body': jsonDecode(req.body)});
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        if (req.url.path.endsWith('/signal')) {
          sentSignals.add(Map<String, dynamic>.from(jsonDecode(req.body) as Map));
          return http.Response(jsonEncode({'ok': true, 'delivered': true}), 200);
        }
        return http.Response('{}', 404);
      }),
    );
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = const AuthSession(
        userId: 'usr_wahib',
        username: 'wahibjosh',
        displayName: 'Wahib Josh',
        role: 'reporter',
        roleOrDefault: 'reporter',
        verified: true,
        accessToken: 'tok_w',
      );
    final sock = _TestSock();
    final calls = CallSignalingController(api: api, authSession: auth, rtc: StubCallRtcEngine());
    calls.attachRealtime(socket: sock, enablePolling: false);
    addTearDown(() {
      calls.dispose();
      sock.dispose();
      api.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: CallOverlayHost(calls: calls, child: const Scaffold(body: Center(child: Text('Home')))),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Incoming voice call from Admin Commenmin
    sock.emit({
      'type': 'call.signal',
      'packet': {
        'call_id': 'call_adm_live_1',
        'event_id': 'SYSTEM-DIRECTORY',
        'from_user_id': 'usr_adm_1',
        'to_user_id': 'usr_wahib',
        'signal_type': 'offer',
        'media_type': 'voice',
        'caller_name': 'Commenmin',
        'event_title': 'Panggilan Admin Commensys',
        'payload': {'sdp': {'type': 'offer', 'sdp': 'v=0'}},
        'created_at_ms': 1001,
      },
    });
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('incoming_call_accept_btn')));
    await tester.pumpAndSettle();

    expect(calls.phase, CallPhase.active);
    expect(calls.activeCall!.mediaMode, CallMediaMode.voice);
    expect(find.byKey(const Key('call_ctrl_upgrade_video_btn')), findsOneWidget);

    // 2. Tap Voice -> Video switch button -> upgrades in-place without re-ringing!
    await tester.tap(find.byKey(const Key('call_ctrl_upgrade_video_btn')));
    await tester.pumpAndSettle();

    expect(calls.phase, CallPhase.active);
    expect(calls.activeCall!.mediaMode, CallMediaMode.video);
    expect(calls.rtc.isCamEnabled, isTrue);
    expect(find.byKey(const Key('call_video_stage')), findsOneWidget);
    expect(sentSignals.any((s) => s['signalType'] == 'renegotiate_offer' && s['mediaType'] == 'video'), isTrue);
    expect(mediaPatches.any((m) => m['path'] == '/api/calls/sessions/call_adm_live_1/media'), isTrue);

    // 3. Receive livekit_join with mediaType='voice' (1-vs-1 Lego conflict downgrade!) -> downgrades smoothly to Voice stage!
    sock.emit({
      'type': 'call.signal',
      'packet': {
        'call_id': 'call_adm_live_1',
        'signal_type': 'livekit_join',
        'media_type': 'voice',
        'payload': {
          'url': 'wss://test.livekit.cloud',
          'token': 'jwt_peer_token',
          'roomName': 'commensys-lego_1',
          'mediaType': 'voice',
          'autoEnableCamera': false,
        },
        'created_at_ms': 1002,
      },
    });
    await tester.pumpAndSettle();
    expect(calls.phase, CallPhase.active);
    expect(calls.rtc.isInLiveKitRoom, isTrue);
    expect(calls.activeCall!.mediaMode, CallMediaMode.voice);
    expect(calls.rtc.isCamEnabled, isFalse);

    // 4. Receive livekit_join on SAME room with mediaType='video' (Video-majority Lego auto-upgrade!) -> converts immediately to Video!
    sock.emit({
      'type': 'call.signal',
      'packet': {
        'call_id': 'call_adm_live_1',
        'signal_type': 'livekit_join',
        'media_type': 'video',
        'payload': {
          'url': 'wss://test.livekit.cloud',
          'token': 'jwt_peer_token',
          'roomName': 'commensys-lego_1',
          'mediaType': 'video',
          'autoEnableCamera': true,
        },
        'created_at_ms': 1003,
      },
    });
    await tester.pumpAndSettle();
    expect(calls.phase, CallPhase.active);
    expect(calls.rtc.isInLiveKitRoom, isTrue);
    expect(calls.activeCall!.mediaMode, CallMediaMode.video);
    expect(calls.rtc.isCamEnabled, isTrue);
    expect(find.byKey(const Key('call_video_stage')), findsOneWidget);

    // 5. Receive explicit media_mode='voice' -> downgrades back to Voice cleanly without dropping LiveKit
    sock.emit({
      'type': 'call.signal',
      'packet': {
        'call_id': 'call_adm_live_1',
        'signal_type': 'media_mode',
        'media_type': 'voice',
        'payload': {'mediaType': 'voice', 'reason': 'conflict_default_voice'},
        'created_at_ms': 1004,
      },
    });
    await tester.pumpAndSettle();
    expect(calls.phase, CallPhase.active);
    expect(calls.activeCall!.mediaMode, CallMediaMode.voice);
    expect(calls.rtc.isCamEnabled, isFalse);

    // 6. Receive livekit_leave (when Admin long-holds to separate Lego) -> cleanly leaves LiveKit, call stays active
    sock.emit({
      'type': 'call.signal',
      'packet': {
        'call_id': 'call_adm_live_1',
        'signal_type': 'livekit_leave',
        'media_type': 'voice',
        'payload': {'sessionId': 'call_adm_live_1'},
        'created_at_ms': 1005,
      },
    });
    await tester.pumpAndSettle();
    expect(calls.phase, CallPhase.active);
    expect(calls.rtc.isInLiveKitRoom, isFalse);

    await tester.tap(find.byKey(const Key('call_ctrl_hangup_btn')));
    await tester.pumpAndSettle();
    expect(calls.phase, CallPhase.idle);
  });

  testWidgets('Main App stays P2P POV, defers LiveKit until Accept, and shows WA-style top Call-Waiting banner with distinct tone', (tester) async {
    final sentSignals = <Map<String, dynamic>>[];
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/calls/ice-config') {
          return http.Response(jsonEncode({'iceServers': [{'urls': 'stun:stun.l.google.com:19302'}]}), 200);
        }
        if (req.url.path.endsWith('/signal')) {
          final body = Map<String, dynamic>.from(jsonDecode(req.body) as Map);
          sentSignals.add(body);
          final isBusyTarget = req.url.path.contains('/usr_busy_peer/') && body['signalType'] == 'offer';
          return http.Response(jsonEncode({'ok': true, 'delivered': true, if (isBusyTarget) 'inAnotherCall': true}), 200);
        }
        return http.Response(jsonEncode({'ok': true, 'signals': []}), 200);
      }),
    );
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = const AuthSession(
        userId: 'usr_dewi', username: 'dewi', displayName: 'Dewi Lestari',
        role: 'volunteer', roleOrDefault: 'volunteer', verified: true, accessToken: 'tok_d',
      );
    final sock = _TestSock();
    final spyRtc = _CallWaitingSpyRtc();
    final calls = CallSignalingController(api: api, authSession: auth, rtc: spyRtc);
    calls.attachRealtime(socket: sock, enablePolling: false);
    addTearDown(() { calls.dispose(); sock.dispose(); api.dispose(); });

    await tester.pumpWidget(
      MaterialApp(home: CallOverlayHost(calls: calls, child: const Scaffold(body: Center(child: Text('Main'))))),
    );
    await tester.pumpAndSettle();

    // 1. Incoming Call 1 + early livekit_join while still ringingIn -> MUST NOT auto-join LiveKit before Accept!
    sock.emit({
      'type': 'call.signal',
      'packet': {
        'call_id': 'call_primary_1', 'event_id': 'SYSTEM-DIRECTORY', 'from_user_id': 'usr_adm_1',
        'to_user_id': 'usr_dewi', 'signal_type': 'offer', 'media_type': 'voice',
        'caller_name': 'Commenmin', 'event_title': 'Panggilan Admin',
        'payload': {'sdp': {'type': 'offer', 'sdp': 'v=0'}}, 'created_at_ms': 2001,
      },
    });
    sock.emit({
      'type': 'call.signal',
      'packet': {
        'call_id': 'call_primary_1', 'signal_type': 'livekit_join', 'media_type': 'video',
        'payload': {'url': 'wss://lk.test', 'token': 'tok', 'roomName': 'commensys-lego_9', 'mediaType': 'video', 'autoEnableCamera': true},
        'created_at_ms': 2002,
      },
    });
    await tester.pumpAndSettle();
    expect(calls.phase, CallPhase.ringingIn, reason: 'Must remain ringing until user taps Accept');
    expect(spyRtc.isInLiveKitRoom, isFalse, reason: 'Must NOT auto-join LiveKit while still ringingIn');
    expect(calls.activeCall?.mediaMode, CallMediaMode.video, reason: 'Media mode upgrades to video while ringing');

    // Accept Call 1 -> now joins stashed LiveKit room with 1-on-1 P2P POV (remoteParticipantCount == 1)
    await tester.tap(find.byKey(const Key('incoming_call_accept_btn')));
    await tester.pumpAndSettle();
    expect(calls.phase, CallPhase.active);
    expect(spyRtc.isInLiveKitRoom, isTrue);
    expect(spyRtc.remoteParticipantCount, 1, reason: 'Main App POV must stay pure 1-on-1 P2P');

    // 2. While active in Call 1, a 2nd incoming call arrives -> WA-style top banner + distinct waiting tone + 'busy' reply!
    sock.emit({
      'type': 'call.signal',
      'packet': {
        'call_id': 'call_waiting_2', 'event_id': 'INC-77', 'from_user_id': 'usr_pelapor_2',
        'to_user_id': 'usr_dewi', 'signal_type': 'offer', 'media_type': 'voice',
        'caller_name': 'Bima Pratama', 'event_title': 'Laporan Banjir',
        'payload': {'sdp': {'type': 'offer', 'sdp': 'v=0'}}, 'created_at_ms': 2003,
      },
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('incoming_call_waiting_banner')), findsOneWidget);
    expect(find.text('Bima Pratama'), findsOneWidget);
    expect(find.text('Panggilan Suara Masuk'), findsOneWidget);
    expect(find.textContaining('Dalam panggilan lain'), findsNothing);
    expect(find.text('Tolak'), findsNothing);
    expect(find.text('Jawab & Ganti'), findsNothing);
    expect(find.descendant(of: find.byKey(const Key('waiting_call_accept_btn')), matching: find.byIcon(Icons.smartphone_rounded)), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('waiting_call_decline_btn')), matching: find.byIcon(Icons.call_end_rounded)), findsOneWidget);
    expect(spyRtc.waitingToneStarts, 1, reason: 'Distinct call-waiting tone must ring instead of normal ringtone');
    expect(sentSignals.any((s) => s['callId'] == 'call_waiting_2' && s['signalType'] == 'busy'), isTrue);

    // 3. Tapping Decline circle dismisses top banner & sends reject(in_another_call) while Call 1 stays 100% active!
    await tester.tap(find.byKey(const Key('waiting_call_decline_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('incoming_call_waiting_banner')), findsNothing);
    expect(spyRtc.waitingToneStops, greaterThanOrEqualTo(1));
    expect(calls.phase, CallPhase.active);
    expect(calls.activeCall?.callId, 'call_primary_1');
    expect(sentSignals.any((s) => s['callId'] == 'call_waiting_2' && s['signalType'] == 'reject'), isTrue);

    // 3b. Commenmin Video waiting call shows single avatar (zero double shield), "Panggilan Video Masuk", & video icon in green circle
    sock.emit({
      'type': 'call.signal',
      'packet': {
        'call_id': 'call_waiting_adm', 'event_id': 'INC-80', 'from_user_id': 'usr_adm_seed',
        'to_user_id': 'usr_dewi', 'signal_type': 'offer', 'media_type': 'video',
        'caller_name': 'Commenmin', 'event_title': 'Laporan Banjir',
        'payload': {'sdp': {'type': 'offer', 'sdp': 'v=0'}}, 'created_at_ms': 20035,
      },
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('waiting_call_commenmin_avatar')), findsOneWidget);
    expect(find.byKey(const Key('call_os_notif_shield_circle')), findsNothing);
    expect(find.text('Panggilan Video Masuk'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('waiting_call_accept_btn')), matching: find.byIcon(Icons.videocam_rounded)), findsOneWidget);
    await tester.tap(find.byKey(const Key('waiting_call_decline_btn')));
    await tester.pumpAndSettle();

    // 4. Another waiting call arrives -> tapping Accept circle ends Call 1 and switches cleanly to Call 3!
    sock.emit({
      'type': 'call.signal',
      'packet': {
        'call_id': 'call_waiting_3', 'event_id': 'INC-88', 'from_user_id': 'usr_pelapor_3',
        'to_user_id': 'usr_dewi', 'signal_type': 'offer', 'media_type': 'voice',
        'caller_name': 'Fikri Pratama', 'event_title': 'Pohon Tumbang',
        'payload': {'sdp': {'type': 'offer', 'sdp': 'v=0'}}, 'created_at_ms': 2004,
      },
    });
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('waiting_call_accept_btn')));
    await tester.pumpAndSettle();
    expect(calls.phase, CallPhase.active);
    expect(calls.activeCall?.callId, 'call_waiting_3');
    expect(find.byKey(const Key('incoming_call_waiting_banner')), findsNothing);

    await calls.endOrRejectCall();
    await tester.pumpAndSettle();

    // 5. Outgoing call from Main App to a busy peer displays 'Dalam panggilan lain...'
    final started = await calls.startOutgoingCall(
      eventId: 'INC-99', targetUserId: 'usr_busy_peer', targetName: 'Sari',
      eventTitle: 'Darurat', mediaMode: CallMediaMode.voice,
    );
    expect(started, isTrue);
    expect(calls.statusMessage, 'Dalam panggilan lain...');
    await calls.endOrRejectCall();
  });
}

class _CallWaitingSpyRtc extends StubCallRtcEngine {
  int waitingToneStarts = 0;
  int waitingToneStops = 0;

  @override
  void startCallWaitingTone() => waitingToneStarts++;

  @override
  void stopCallWaitingTone() => waitingToneStops++;
}

