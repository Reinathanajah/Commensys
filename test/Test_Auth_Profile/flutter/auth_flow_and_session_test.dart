import 'dart:convert';

import 'package:commencys/app_shell.dart';
import 'package:commencys/main.dart';
import 'package:commencys/screens/auth_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth/session_token_validator.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/widgets/auth/auth_form_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../Test_Support/flutter/auth_report_fakes.dart';

class _MemSecureStorage implements FlutterSecureStorage {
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
  testWidgets(
    'INT01 Sign-Up validation, OTP verification via keypad, and cold session restore/logout',
    (tester) async {
      final state = <String, dynamic>{};
      final api = buildStatefulFakeApi(state);
      final storage = _MemSecureStorage();
      final auth = AuthSessionService(api: api, storage: storage);
      var authed = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: AuthScreen(
            authSession: auth,
            initialStep: AuthStep.signUp,
            onAuthenticated: () => authed += 1,
          ),
        ),
      );

      final fields = find.byType(TextField);
      // 1. Validation check: mismatched password
      await tester.enterText(fields.at(0), 'citizentest');
      await tester.enterText(fields.at(1), 'citizen@test.id');
      await tester.enterText(fields.at(2), 'Pass1234!');
      await tester.enterText(fields.at(3), 'Mismatch1!');
      await tester.tap(find.widgetWithText(AuthActionButton, 'Sign Up'));
      await tester.pump();
      expect(
        find.textContaining('Konfirmasi password tidak cocok'),
        findsOneWidget,
      );

      // 2. Fix confirmation & submit signUp -> advances to OTP view
      await tester.enterText(fields.at(3), 'Pass1234!');
      await tester.tap(find.widgetWithText(AuthActionButton, 'Sign Up'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Check your Email'), findsOneWidget);

      // 3. Wrong 6-digit OTP fails safely and stays unauthenticated
      await tester.enterText(find.byKey(const Key('otp_native_input')), '111111');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(authed, 0);

      // 4. Correct 6-digit OTP '202688' succeeds and persists token
      await tester.enterText(find.byKey(const Key('otp_native_input')), '202688');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(authed, 1);
      expect(auth.currentSession?.username, 'citizentest');

      // 5. Cold restore recovers session from FlutterSecureStorage; signOut clears + calls offline/logout
      final restoredService = AuthSessionService(api: api, storage: storage);
      final restored = await restoredService.restoreSession();
      expect(restored?.username, 'citizentest');
      expect(restored?.accessToken, 'jwt.registered');

      await restoredService.signOut();
      expect(restoredService.currentSession, isNull);
      expect(
        state['calls'],
        containsAll(['POST /api/presence/offline', 'POST /api/auth/logout']),
      );

      auth.dispose();
      restoredService.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'CommencysApp root gate redirects unauthenticated to AuthScreen and opens AppShell on login',
    (tester) async {
      final state = <String, dynamic>{};
      final api = buildStatefulFakeApi(state);
      final auth = AuthSessionService(api: api, inMemoryOnly: true);

      await tester.pumpWidget(CommencysApp(authSession: auth));
      await tester.pump();
      expect(find.byType(AuthScreen), findsOneWidget);
      expect(find.byType(AppShell), findsNothing);

      await auth.signIn(username: 'wahibjosh', password: 'joshwahib');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(AppShell), findsOneWidget);

      await auth.signOut();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(AuthScreen), findsOneWidget);

      auth.dispose();
      api.dispose();
    },
  );

  test(
    'Session management clears expired JWT, 401 backend restore, forced /auth URL, and live 401 rejection',
    () async {
      String makeJwt(int expEpochS) {
        final h = base64Url.encode(utf8.encode('{"alg":"HS256"}')).replaceAll('=', '');
        final p = base64Url.encode(utf8.encode('{"sub":"u1","exp":$expEpochS}')).replaceAll('=', '');
        return '$h.$p.sig';
      }

      final expiredJwt = makeJwt(1000);
      final validJwt = makeJwt(DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000 + 3600);
      expect(isJwtTokenExpired(expiredJwt), isTrue);
      expect(isJwtTokenExpired(validJwt), isFalse);
      expect(isJwtTokenExpired('jwt.login.otp'), isFalse);
      expect(shouldForceIntroFromWebUrl(Uri.parse('http://127.0.0.1:8080/auth')), isTrue);
      expect(shouldForceIntroFromWebUrl(Uri.parse('http://127.0.0.1:8080/?intro=1')), isTrue);
      expect(shouldForceIntroFromWebUrl(Uri.parse('http://127.0.0.1:8080/')), isFalse);

      var rejectMe = true;
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        client: MockClient((req) async {
          if (req.url.path == '/api/auth/me' && rejectMe) {
            return http.Response(jsonEncode({'detail': 'Unauthorized'}), 401);
          }
          if (req.url.path == '/api/presence/users') {
            return http.Response(jsonEncode({'detail': 'Unauthorized'}), 401);
          }
          return http.Response(jsonEncode({'id': 'u1', 'username': 'warga', 'role': 'reporter'}), 200);
        }),
      );
      final storage = _MemSecureStorage();
      await storage.write(
        key: 'commencys.auth.session.v1',
        value: jsonEncode({'access_token': expiredJwt, 'user': {'id': 'u1', 'username': 'warga', 'role': 'reporter'}}),
      );
      final authExpired = AuthSessionService(api: api, storage: storage);
      expect(await authExpired.restoreSession(), isNull);
      expect(await storage.read(key: 'commencys.auth.session.v1'), isNull);

      // Valid non-expired token rejected by backend 401 on cold restore is also wiped
      await storage.write(
        key: 'commencys.auth.session.v1',
        value: jsonEncode({'access_token': validJwt, 'user': {'id': 'u1', 'username': 'warga', 'role': 'reporter'}}),
      );
      expect(await authExpired.restoreSession(), isNull);
      expect(await storage.read(key: 'commencys.auth.session.v1'), isNull);

      // Live 200 session invalidates automatically when active Bearer token receives 401 from /api/presence/users
      rejectMe = false;
      await storage.write(
        key: 'commencys.auth.session.v1',
        value: jsonEncode({'access_token': validJwt, 'user': {'id': 'u1', 'username': 'warga', 'role': 'reporter'}}),
      );
      final liveAuth = AuthSessionService(api: api, storage: storage);
      final restored = await liveAuth.restoreSession(
        webUriOverride: Uri.parse('http://127.0.0.1:8080/auth'),
      );
      expect(restored, isNull);
      await storage.write(
        key: 'commencys.auth.session.v1',
        value: jsonEncode({'access_token': validJwt, 'user': {'id': 'u1', 'username': 'warga', 'role': 'reporter'}}),
      );
      final restoredOk = await liveAuth.restoreSession(
        webUriOverride: Uri.parse('http://127.0.0.1:8080/'),
      );
      expect(restoredOk, isNotNull);
      await expectLater(
        () => api.fetchActiveUsers(authorizationHeader: restoredOk!.authorizationHeader),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);
      expect(liveAuth.currentSession, isNull);

      authExpired.dispose();
      liveAuth.dispose();
      api.dispose();
    },
  );
}
