import 'dart:async';
import 'dart:convert';

import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/calls/call_models.dart';
import 'package:commencys/services/calls/call_rtc_engine_stub.dart';
import 'package:commencys/services/calls/call_signaling_controller.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/calls/call_overlay_host.dart';
import 'package:commencys/widgets/calls/call_page_exit_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _VideoTestSocket extends CoordinationSocket {
  final StreamController<Map<String, dynamic>> _ctrl = StreamController<Map<String, dynamic>>.broadcast();
  _VideoTestSocket() : super(url: 'ws://127.0.0.1:8000/ws/alerts');
  @override
  Stream<Map<String, dynamic>> get messages => _ctrl.stream;
  void emit(Map<String, dynamic> frame) => _ctrl.add(frame);
  @override
  Future<void> dispose() async => _ctrl.close();
}

void main() {
  testWidgets(
    'Video Call uses same page-exit animation, blurred deep-navy + static avatar when remote cam off, fades to remote video when cam on, bottom-right PiP without shifting controls, & circling flip animation',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final sentSignals = <Map<String, dynamic>>[];
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        client: MockClient((req) async {
          if (req.url.path == '/api/calls/ice-config') {
            return http.Response(jsonEncode({'iceServers': [{'urls': 'stun:stun.l.google.com:19302'}]}), 200);
          }
          if (req.url.path == '/api/calls/signals') {
            return http.Response(jsonEncode({'signals': [], 'ok': true}), 200);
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
      final sock = _VideoTestSocket();
      final calls = CallSignalingController(api: api, authSession: auth, rtc: StubCallRtcEngine());
      calls.attachRealtime(socket: sock, enablePolling: false);
      addTearDown(() {
        calls.dispose();
        sock.dispose();
        api.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: CallOverlayHost(
            calls: calls,
            child: const Scaffold(
              body: Column(
                children: [
                  CallPageExitItem(key: Key('vid_exit_left'), direction: CallExitDirection.left, order: 0, child: Text('Left')),
                  CallPageExitItem(key: Key('vid_exit_right'), direction: CallExitDirection.right, order: 1, child: Text('Right')),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Start outgoing VIDEO call -> page exits symmetrically just like Voice Call
      final started = await calls.startOutgoingCall(
        eventId: 'INC-VID-1',
        targetUserId: 'usr_rei',
        targetName: 'Reinathan Ezkhiel',
        eventTitle: 'Pohon Tumbang Gerbang Kukusan',
        mediaMode: CallMediaMode.video,
      );
      expect(started, isTrue);
      await tester.pumpAndSettle();

      final leftSlide = tester.widget<AnimatedSlide>(find.descendant(of: find.byKey(const Key('vid_exit_left')), matching: find.byType(AnimatedSlide)));
      final rightSlide = tester.widget<AnimatedSlide>(find.descendant(of: find.byKey(const Key('vid_exit_right')), matching: find.byType(AnimatedSlide)));
      expect(leftSlide.offset.dx, lessThan(0));
      expect(rightSlide.offset.dx, greaterThan(0));

      // 2. While remote cam is OFF: semi-blurred translucent backdrop over live screen + STATIC centered avatar (no heartbeat)
      final activeMat = tester.widget<Material>(find.byKey(const Key('active_call_overlay')));
      expect(activeMat.color, Colors.transparent);
      expect(find.byKey(const Key('call_video_stage')), findsOneWidget);
      expect(find.byKey(const Key('call_video_navy_blur_filter')), findsOneWidget);
      expect(find.byKey(const Key('call_video_avatar_static')), findsOneWidget);
      expect(find.byKey(const Key('call_voice_avatar_pulse')), findsNothing);
      final blurOpBefore = tester.widget<AnimatedOpacity>(find.byKey(const Key('call_video_blur_backdrop_opacity')));
      expect(blurOpBefore.opacity, 1.0);

      // 3. Complete 4-button video footer (Flip Camera ONLY on local camera preview) & local PiP at bottom-right
      expect(find.byKey(const Key('call_ctrl_mute_btn')), findsOneWidget);
      expect(find.byKey(const Key('call_ctrl_cam_btn')), findsOneWidget);
      expect(find.byKey(const Key('call_ctrl_flip_btn')), findsNothing);
      expect(find.byKey(const Key('call_ctrl_speaker_btn')), findsOneWidget);
      expect(find.byKey(const Key('call_ctrl_hangup_btn')), findsOneWidget);

      // Flip camera icon exists ONLY on local camera preview (enlarged, >= 44px hit target) using pure circling arrows
      expect(find.byKey(const Key('call_local_pip_flip_btn')), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('call_local_pip_flip_btn'))).width, greaterThanOrEqualTo(44.0));
      final pipFlipIcon = tester.widget<Icon>(
        find.descendant(of: find.byKey(const Key('call_local_pip_flip_rotation')), matching: find.byType(Icon)),
      );
      expect(pipFlipIcon.icon, Icons.sync_rounded);
      expect(pipFlipIcon.size, greaterThanOrEqualTo(20.0));
      expect(find.byIcon(Icons.cameraswitch_rounded), findsNothing);

      final controlsRectBefore = tester.getRect(find.byKey(const Key('call_controls_bar')));
      final pipRect = tester.getRect(find.byKey(const Key('call_local_pip_container')));
      final pipContainer = tester.widget<Container>(find.byKey(const Key('call_local_pip_container')));
      expect((pipContainer.decoration! as BoxDecoration).border, isNull);
      expect(find.byKey(const Key('call_controls_slide_up')), findsOneWidget);
      expect(pipRect.width, greaterThanOrEqualTo(116.0));
      expect(pipRect.height, greaterThanOrEqualTo(160.0));
      expect(pipRect.right, greaterThan(350.0));
      expect(pipRect.bottom, lessThanOrEqualTo(controlsRectBefore.top + 2.0));

      // 4. Tapping camera-preview Flip triggers circling AnimatedRotation (0 -> 1 turn) and switches front/back camera
      expect(calls.rtc.isFrontCamera, isTrue);
      await tester.tap(find.byKey(const Key('call_local_pip_flip_btn')));
      await tester.pumpAndSettle();
      expect(calls.rtc.isFrontCamera, isFalse);
      final pipRot = tester.widget<AnimatedRotation>(find.byKey(const Key('call_local_pip_flip_rotation')));
      expect(pipRot.turns, 1.0);

      // 5. Multi-round Camera & Mute toggle stability (Round 1, Round 2, Round 3) — local video view stays mounted
      for (var round = 0; round < 3; round++) {
        await tester.tap(find.byKey(const Key('call_ctrl_mute_btn')));
        await tester.pump();
        expect(calls.rtc.isMuted, isTrue);
        await tester.tap(find.byKey(const Key('call_ctrl_mute_btn')));
        await tester.pump();
        expect(calls.rtc.isMuted, isFalse);

        await tester.tap(find.byKey(const Key('call_ctrl_cam_btn')));
        await tester.pumpAndSettle();
        expect(calls.rtc.isCamEnabled, isFalse);
        expect(tester.widget<AnimatedOpacity>(find.byKey(const Key('call_local_pip_opacity'))).opacity, 0.0);
        expect(find.byKey(const Key('call_local_video_view')), findsOneWidget);
        expect(tester.getRect(find.byKey(const Key('call_controls_bar'))), controlsRectBefore);

        await tester.tap(find.byKey(const Key('call_ctrl_cam_btn')));
        await tester.pumpAndSettle();
        expect(calls.rtc.isCamEnabled, isTrue);
        expect(tester.widget<AnimatedOpacity>(find.byKey(const Key('call_local_pip_opacity'))).opacity, 1.0);
        expect(find.byKey(const Key('call_local_video_view')), findsOneWidget);
        expect(tester.getRect(find.byKey(const Key('call_controls_bar'))), controlsRectBefore);
      }

      // 6. Remote answers -> still blurred until remote turns camera ON -> then fades out blur & shows remote video
      final activeCallId = calls.activeCall!.callId;
      sock.emit({
        'type': 'call.signal',
        'packet': {
          'call_id': activeCallId,
          'signal_type': 'answer',
          'payload': {'sdp': {'type': 'answer', 'sdp': 'v=0'}},
          'created_at_ms': 3001,
        },
      });
      await tester.pumpAndSettle();
      expect(calls.phase, CallPhase.active);
      expect(tester.widget<AnimatedOpacity>(find.byKey(const Key('call_video_blur_backdrop_opacity'))).opacity, 1.0);

      // Remote turns camera ON -> blur backdrop fades out to 0.0, remote video fades in to 1.0
      sock.emit({
        'type': 'call.signal',
        'packet': {
          'call_id': activeCallId,
          'signal_type': 'cam_state',
          'payload': {'enabled': true},
          'created_at_ms': 3002,
        },
      });
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(find.byKey(const Key('call_video_blur_backdrop_opacity'))).opacity, 0.0);
      expect(tester.widget<AnimatedOpacity>(find.byKey(const Key('call_remote_video_opacity'))).opacity, 1.0);
      expect(find.byKey(const Key('call_remote_video_view')), findsOneWidget);

      // Remote turns camera OFF again -> gracefully fades back to blurred navy + static avatar
      sock.emit({
        'type': 'call.signal',
        'packet': {
          'call_id': activeCallId,
          'signal_type': 'cam_state',
          'payload': {'enabled': false},
          'created_at_ms': 3003,
        },
      });
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(find.byKey(const Key('call_video_blur_backdrop_opacity'))).opacity, 1.0);
      expect(tester.widget<AnimatedOpacity>(find.byKey(const Key('call_remote_video_opacity'))).opacity, 0.0);

      // Hangup cleans up cleanly
      await tester.tap(find.byKey(const Key('call_ctrl_hangup_btn')));
      await tester.pumpAndSettle();
      expect(calls.phase, CallPhase.idle);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Incoming In-App Video Call blurs into full-screen front camera preview with centered avatar, 2:1 swipe up/down handle, slide-up controls, and Genie collapse to borderless PiP',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final sentSignals = <Map<String, dynamic>>[];
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        client: MockClient((req) async {
          if (req.url.path == '/api/calls/ice-config') {
            return http.Response(jsonEncode({'iceServers': [{'urls': 'stun:stun.l.google.com:19302'}]}), 200);
          }
          if (req.url.path == '/api/calls/signals') {
            return http.Response(jsonEncode({'signals': [], 'ok': true}), 200);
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
          userId: 'usr_rei',
          username: 'reinathan',
          displayName: 'Reinathan Ezkhiel',
          role: 'volunteer',
          roleOrDefault: 'volunteer',
          verified: true,
          accessToken: 'tok_r',
        );
      final sock = _VideoTestSocket();
      final calls = CallSignalingController(api: api, authSession: auth, rtc: StubCallRtcEngine());
      calls.attachRealtime(socket: sock, enablePolling: false);
      addTearDown(() {
        calls.dispose();
        sock.dispose();
        api.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: CallOverlayHost(
            calls: calls,
            child: const Scaffold(
              body: CallPageExitItem(key: Key('callee_page_el'), direction: CallExitDirection.left, order: 0, child: Text('Active Page')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Incoming video call arrives IN APP -> blur + full-screen local camera preview + swipe handle
      sock.emit({
        'type': 'call.signal',
        'packet': {
          'call_id': 'call_in_vid_1',
          'event_id': 'INC-V1',
          'from_user_id': 'usr_wahib',
          'to_user_id': 'usr_rei',
          'signal_type': 'offer',
          'media_type': 'video',
          'caller_name': 'Wahib Josh',
          'event_title': 'Pohon Tumbang Gerbang Kukusan',
          'payload': {'sdp': {'type': 'offer', 'sdp': 'v=0'}},
          'created_at_ms': 4001,
        },
      });
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('incoming_call_overlay')), findsOneWidget);
      expect(find.byKey(const Key('incoming_video_blur_backdrop')), findsOneWidget);
      expect(find.byKey(const Key('incoming_video_self_preview')), findsOneWidget);
      expect(calls.rtc.localVideoBlurSigma, greaterThan(0.0));
      expect(find.byKey(const Key('incoming_call_dual_echo')), findsOneWidget);
      expect(find.byKey(const Key('incoming_swipe_up_arrows')), findsOneWidget);
      expect(find.byKey(const Key('incoming_swipe_down_arrows')), findsOneWidget);
      expect(find.byKey(const Key('incoming_call_swipe_handle')), findsOneWidget);

      // 2. Swipe DOWN >= 38px declines call (2:1 shorter travel than 76px upward accept)
      await tester.drag(find.byKey(const Key('incoming_call_swipe_handle')), const Offset(0, 48));
      await tester.pumpAndSettle();
      expect(calls.phase, CallPhase.idle);
      expect(sentSignals.any((s) => s['signalType'] == 'reject'), isTrue);

      // 3. Second incoming video call -> swipe UP >= 76px accepts & triggers Genie PiP + slide-up controls
      sock.emit({
        'type': 'call.signal',
        'packet': {
          'call_id': 'call_in_vid_2',
          'event_id': 'INC-V1',
          'from_user_id': 'usr_wahib',
          'to_user_id': 'usr_rei',
          'signal_type': 'offer',
          'media_type': 'video',
          'caller_name': 'Wahib Josh',
          'event_title': 'Pohon Tumbang Gerbang Kukusan',
          'payload': {'sdp': {'type': 'offer', 'sdp': 'v=0'}},
          'created_at_ms': 4002,
        },
      });
      await tester.pumpAndSettle();

      await tester.drag(find.byKey(const Key('incoming_call_swipe_handle')), const Offset(0, -90));
      await tester.pumpAndSettle();

      expect(calls.phase, CallPhase.active);
      expect(calls.acceptedFromVideoPreview, isTrue);
      expect(calls.rtc.localVideoBlurSigma, 0.0);
      expect(find.byKey(const Key('active_call_overlay')), findsOneWidget);
      expect(find.byKey(const Key('call_local_pip_genie_motion')), findsOneWidget);
      expect(find.byKey(const Key('call_controls_slide_up')), findsOneWidget);
      final pipContainer = tester.widget<Container>(find.byKey(const Key('call_local_pip_container')));
      expect((pipContainer.decoration! as BoxDecoration).border, isNull);

      await tester.tap(find.byKey(const Key('call_ctrl_hangup_btn')));
      await tester.pumpAndSettle();
      expect(calls.phase, CallPhase.idle);
      expect(tester.takeException(), isNull);
    },
  );
}
