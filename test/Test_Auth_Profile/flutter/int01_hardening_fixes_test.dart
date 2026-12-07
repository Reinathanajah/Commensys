import 'dart:convert';

import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/auth/auth_otp_actions.dart';
import 'package:commencys/screens/auth/auth_validators.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/coherence/pipeline_event_merger.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/services/offline/offline_queue_storage.dart';
import 'package:commencys/services/offline/offline_submission_queue.dart';
import 'package:commencys/services/offline/queued_submission.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/auth/auth_otp_view.dart';
import 'package:commencys/widgets/sos/sos_drawer_category_grid.dart';
import 'package:commencys/widgets/sos/sos_top_left_dock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

import '../../Test_Support/flutter/fake_ws_channel.dart';

class _MemStorage implements FlutterSecureStorage {
  final Map<String, String> _store = {};
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _store[key];
  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      _store.remove(key);
    } else {
      _store[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _store.remove(key);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'F01-80 & F01-83: Sign-up validates email+symbol and OTP fallback prefers email over phone',
    () async {
      expect(
        validateSignUpInputs(
          username: 'budi',
          phone: '+6281234',
          email: 'invalid-email',
          password: 'PasswordUji2026!',
          confirmPassword: 'PasswordUji2026!',
        ),
        isNotNull,
      );
      expect(
        validateSignUpInputs(
          username: 'budi',
          phone: '+6281234',
          email: 'budi@commensys.id',
          password: 'Password2026',
          confirmPassword: 'Password2026',
        ),
        contains('simbol'),
      );
      expect(
        validateSignUpInputs(
          username: 'budi',
          phone: '+6281234',
          email: 'budi@commensys.id',
          password: 'PasswordUji2026!',
          confirmPassword: 'PasswordUji2026!',
        ),
        isNull,
      );

      String? verifiedIdentifier;
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        client: MockClient((req) async {
          if (req.url.path == '/api/auth/verify-otp') {
            verifiedIdentifier =
                (jsonDecode(req.body) as Map)['identifier'] as String?;
            return http.Response(jsonEncode({'verified': true}), 200);
          }
          return http.Response('{}', 200);
        }),
      );
      final auth = AuthSessionService(api: api, storage: _MemStorage());
      final err = await performVerifyOtp(
        sessionService: auth,
        phone: '+62811111',
        email: 'budi@commensys.id',
        otpCode: '123456',
      );
      expect(err, isNull);
      expect(verifiedIdentifier, 'budi@commensys.id');
      api.dispose();
    },
  );

  testWidgets(
    'F01-92, F01-78, F01-85: OTP view has no title bypass; dock defaults honest; 6-category grid',
    (tester) async {
      var resendCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AuthOtpView(
              email: 'u@commensys.id',
              otpCode: '',
              isOtpVerified: false,
              cursorBlinkAnimation: const AlwaysStoppedAnimation(1.0),
              onOtpDigit: (_) {},
              onOtpBackspace: () {},
              onResendOtp: () => resendCalls += 1,
            ),
          ),
        ),
      );
      await tester.tap(find.text('Check your Email'));
      await tester.pump();
      expect(resendCalls, 0);

      String selected = 'Medis';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  SosTopLeftDock(
                    isSidebarOpen: true,
                    reporterMode: 'sos',
                    gpsAccuracy: 0,
                    onToggleSidebar: () {},
                    onModeChanged: (_) {},
                    onAccuracyTap: () {},
                    onAccountTap: () {},
                    onSettingsTap: () {},
                  ),
                  SosDrawerCategoryGrid(
                    selectedCategory: selected,
                    onCategoryChanged: (c) => selected = c,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.textContaining('Lokasi belum dikonfirmasi'), findsOneWidget);
      expect(find.text('Fasilkom UI'), findsNothing);
      for (final cat in [
        'Medis',
        'Kebakaran',
        'Keamanan',
        'Fasilitas',
        'Kecelakaan',
        'Lainnya',
      ]) {
        expect(find.text(cat), findsOneWidget);
      }
      await tester.tap(find.text('Kecelakaan'));
      expect(selected, 'Kecelakaan');
    },
  );

  test(
    '1.3, 3.1, 5.1, F01-82, F013-104: uploadMedia, null accuracy, 401 queue retention, WS presence, Rule C',
    () async {
      String? lastPath;
      var incSeq = 0;
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        client: MockClient((req) async {
          lastPath = req.url.path;
          if (req.url.path == '/api/media/upload') {
            final upBody = jsonDecode(req.body) as Map<String, dynamic>;
            expect(upBody.containsKey('data_base64'), isTrue);
            return http.Response(jsonEncode({'url': '/api/media/0123456789abcdef0123456789abcdef'}), 200);
          }
          if (req.url.path == '/api/sos') {
            if (req.headers['authorization'] == 'Bearer expired') {
              return http.Response(jsonEncode({'detail': 'Unauthorized'}), 401);
            }
            incSeq += 1;
            return http.Response(
              jsonEncode({
                'id': 'INC-GUARD-$incSeq',
                'title': 'SOS',
                'status': 'broadcast',
                'latitude': -6.36,
                'longitude': 106.83,
                'reporter_ref': 'u1',
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      );

      final uploaded = await api.uploadMedia(kind: 'photo', dataBase64: 'AAAA');
      expect(lastPath, '/api/media/upload');
      expect(uploaded['url'], '/api/media/0123456789abcdef0123456789abcdef');
      expect(
        Incident.fromMap({'id': 'INC-NA', 'title': 'T'}).accuracyM,
        isNull,
      );

      final queue = OfflineSubmissionQueue(
        api: api,
        store: MemoryOfflineQueueStore(),
      );
      await queue.enqueue(
        QueuedSubmission(
          type: 'sos',
          idempotencyKey: 'k-401',
          payload: {'latitude': -6.36, 'longitude': 106.83},
          queuedAt: DateTime.now().toUtc(),
        ),
      );
      await queue.flush(authorizationHeader: 'Bearer expired');
      expect(queue.pendingCount, 1);

      final channel = FakeWebSocketChannel();
      final socket = CoordinationSocket(channelFactory: (_) => channel)
        ..connect();
      final auth = AuthSessionService(api: api, storage: _MemStorage());
      final live = LiveLocationController(
        locationService: LocationService(),
        api: api,
        authSession: auth,
      )..attachSocket(socket);
      await live.setManualPoint(const LatLng(-6.36, 106.83));

      channel.incoming.add(
        jsonEncode({
          'type': 'presence.updated',
          'presence': {
            'user_id': 'u2',
            'username': 'Relawan2',
            'role': 'volunteer',
            'latitude': -6.361,
            'longitude': 106.831,
          },
        }),
      );
      await Future<void>.delayed(Duration.zero);
      expect(live.activeUsers.map((u) => u.userId), contains('u2'));

      channel.incoming.add(
        jsonEncode({'type': 'presence.offline', 'user_id': 'u2'}),
      );
      await Future<void>.delayed(Duration.zero);
      expect(live.activeUsers.where((u) => u.userId == 'u2'), isEmpty);

      final coherence = ReporterCoherenceController(
        api: api,
        authSession: auth,
        liveLocation: live,
      );
      final first = await coherence.dispatchSos(
        idempotencyKey: 'k-1',
        fallbackPoint: const LatLng(-6.36, 106.83),
      );
      expect(coherence.hasActiveBroadcast, isTrue);
      await expectLater(
        () => coherence.dispatchSos(
          idempotencyKey: 'k-2',
          fallbackPoint: const LatLng(-6.36, 106.83),
        ),
        throwsStateError,
      );
      coherence.applyPipelineEvent({'id': first.id, 'status': 'resolved'});
      expect(coherence.hasActiveBroadcast, isFalse);

      // Anonymous/other-user feed entries (reporterRef: null) must not lock an authenticated reporter
      final otherFeed = Incident.fromMap({
        'id': 'INC-OTHER-1',
        'title': 'Kebakaran',
        'status': 'broadcast',
        'latitude': -6.362,
        'longitude': 106.829,
      });
      expect(
        findActiveReporterBroadcast([otherFeed], 'u1'),
        isNull,
      );
      final selfDedupResolved = Incident.fromMap({
        'id': 'INC-SELF-DUP',
        'title': 'SOS',
        'status': 'broadcast',
        'latitude': -6.362,
        'longitude': 106.829,
        'reporter_ref': 'u1',
        'deduplicated_into': first.id,
      });
      expect(
        findActiveReporterBroadcast([selfDedupResolved, first.copyWith(status: 'resolved')], 'u1'),
        isNull,
      );

      live.dispose();
      socket.dispose();
      api.dispose();
    },
  );
}
