import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/calls/call_active_session_controller.dart';
import 'package:commencys/services/calls/call_models.dart';
import 'package:commencys/services/calls/call_rtc_engine_stub.dart';
import 'package:commencys/services/calls/call_signaling_controller.dart';
import 'package:commencys/services/websocket_service.dart';

class _FakeSocket extends CoordinationSocket {
  final StreamController<Map<String, dynamic>> _ctrl = StreamController<Map<String, dynamic>>.broadcast();
  final ValueNotifier<bool> _conn = ValueNotifier<bool>(true);

  @override
  Stream<Map<String, dynamic>> get messages => _ctrl.stream;
  @override
  ValueListenable<bool> get connectionState => _conn;
  @override
  bool get isConnected => _conn.value;

  void emit(Map<String, dynamic> frame) => _ctrl.add(frame);

  @override
  void dispose() {
    _conn.dispose();
    _ctrl.close();
  }
}

class _TrackingRtc extends StubCallRtcEngine {
  int upgradeCalls = 0;
  int teardownCalls = 0;

  @override
  Future<Map<String, dynamic>?> upgradeToVideo() {
    upgradeCalls++;
    return super.upgradeToVideo();
  }

  @override
  Future<void> teardownConnection() {
    teardownCalls++;
    return super.teardownConnection();
  }
}

void main() {
  test('Voice call upgraded by CAD renegotiates SDP when Flutter enables local camera and when P2P media_mode upgrades', () async {
    final sentSignals = <Map<String, dynamic>>[];
    final api = ApiClient(
      baseUrl: 'http://localhost:8000',
      client: MockClient((req) async {
        if (req.url.path == '/api/auth/login') {
          return http.Response(
            jsonEncode({
              'access_token': 'tok-b3-call',
              'token_type': 'bearer',
              'user': {
                'id': 'usr_b3_callee',
                'username': 'b3callee',
                'email': 'b3@commensys.test',
                'phone': '+6281234560001',
                'role': 'reporter',
                'verified': true,
                'display_name': 'Callee B3',
              },
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/signal')) {
          sentSignals.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response(jsonEncode({'ok': true, 'delivered': true}), 200);
        }
        if (req.url.path == '/api/calls/ice-config') {
          return http.Response(jsonEncode({'iceServers': []}), 200);
        }
        return http.Response(jsonEncode({'ok': true}), 200);
      }),
    );

    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    await auth.signIn(username: 'b3callee', password: 'Password123!');
    final socket = _FakeSocket();
    final rtc = _TrackingRtc();
    final calls = CallSignalingController(api: api, authSession: auth, rtc: rtc);
    calls.attachRealtime(socket: socket, enablePolling: false);
    final activeCtrl = CallActiveSessionController(calls);

    // 1. Incoming VOICE call from Admin CAD
    socket.emit({
      'type': 'call.signal',
      'packet': {
        'call_id': 'call_b3_1',
        'event_id': 'SYSTEM-DIRECTORY',
        'from_user_id': 'usr_adm_1',
        'to_user_id': 'usr_b3_callee',
        'signal_type': 'offer',
        'media_type': 'voice',
        'payload': {'sdp': {'type': 'offer', 'sdp': 'v=0\r\nm=audio 9'}},
        'created_at_ms': 1000,
        'caller_name': 'Commenmin',
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(calls.phase, CallPhase.ringingIn);
    await calls.acceptIncomingCall();
    expect(calls.phase, CallPhase.active);
    expect(calls.activeCall?.mediaMode, CallMediaMode.voice);
    expect(rtc.hasPublishedVideoTrack, isFalse);

    // 2. CAD upgrades call to video via renegotiate_offer -> Flutter switches to video, local cam still unpublished
    socket.emit({
      'type': 'call.signal',
      'packet': {
        'call_id': 'call_b3_1',
        'event_id': 'SYSTEM-DIRECTORY',
        'from_user_id': 'usr_adm_1',
        'to_user_id': 'usr_b3_callee',
        'signal_type': 'renegotiate_offer',
        'media_type': 'video',
        'payload': {'sdp': {'type': 'offer', 'sdp': 'v=0\r\nm=video 9'}},
        'created_at_ms': 2000,
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(calls.activeCall?.mediaMode, CallMediaMode.video);
    expect(rtc.isCamEnabled, isFalse);
    expect(rtc.hasPublishedVideoTrack, isFalse);

    // 3. Flutter user taps Camera ON -> MUST run upgradeVoiceToVideo() so SDP renegotiate_offer is emitted!
    await activeCtrl.toggleCamera();
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(rtc.upgradeCalls, 1);
    expect(rtc.isCamEnabled, isTrue);
    expect(rtc.hasPublishedVideoTrack, isTrue);
    expect(
      sentSignals.any((s) => s['signalType'] == 'renegotiate_offer' && s['callId'] == 'call_b3_1'),
      isTrue,
    );

    // 4. Live account.deleted WS frame immediately tears down active call even with enablePolling=false!
    socket.emit({
      'type': 'account.deleted',
      'target_user_id': 'usr_b3_callee',
      'user_id': 'usr_b3_callee',
    });
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(calls.phase, CallPhase.idle);
    expect(calls.activeCall, isNull);
    expect(rtc.teardownCalls, greaterThanOrEqualTo(1));

    activeCtrl.dispose();
    calls.dispose();
    socket.dispose();
    auth.dispose();
    api.dispose();
  });
}
