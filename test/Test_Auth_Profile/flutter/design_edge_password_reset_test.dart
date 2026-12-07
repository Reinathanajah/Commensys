import 'dart:async';
import 'dart:convert';

import 'package:commencys/screens/auth/auth_actions.dart';
import 'package:commencys/screens/auth/password/auth_password_actions.dart';
import 'package:commencys/screens/auth/password/password_strength.dart';
import 'package:commencys/screens/auth_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/app_error_logger.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/widgets/auth/auth_form_widgets.dart';
import 'package:commencys/widgets/auth/auth_otp_view.dart';
import 'package:commencys/widgets/auth/widgets/password_requirements_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

ApiClient _resetMockApi(List<String> calls) => ApiClient(
  client: MockClient((req) async {
    calls.add('${req.method} ${req.url.path}');
    return switch (req.url.path) {
      '/api/auth/password/reset-request' => http.Response(jsonEncode({
        'status': 'reset_link_sent', 'reset_mode': 'magic_link', 'magic_link_sent': true,
        'email': 'warga@commensys.id', 'dev_reset_token': 'tok_reset_hex_64',
        'email_auth_enabled': false, 'email_provider': 'local_outbox', 'expires_in_s': 60,
      }), 200),
      '/api/auth/password/reset' => http.Response(jsonEncode({'status': 'password_reset_complete'}), 200),
      _ => http.Response('{}', 200),
    };
  }),
);

void main() {
  testWidgets('SignUp purges internal Choose your own panel and exposes native AutofillHints for Chrome Password Manager', (tester) async {
    final calls = <String>[];
    final api = _resetMockApi(calls);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);

    await tester.pumpWidget(MaterialApp(home: AuthScreen(authSession: auth, initialStep: AuthStep.signUp, onAuthenticated: () {})));
    await tester.pump(const Duration(milliseconds: 100));

    final pwdField = find.byType(TextField).at(2);
    final emailTf = tester.widget<TextField>(find.byType(TextField).at(1));
    final pwdTf = tester.widget<TextField>(pwdField);
    final confirmTf = tester.widget<TextField>(find.byType(TextField).at(3));
    expect(find.byType(AutofillGroup), findsOneWidget);
    expect(emailTf.keyboardType, TextInputType.emailAddress);
    expect(emailTf.autofillHints, const [AutofillHints.username]);
    expect(pwdTf.autofillHints, const [AutofillHints.newPassword]);
    expect(pwdTf.obscureText, isTrue);
    expect(confirmTf.autofillHints, const [AutofillHints.newPassword]);
    expect(confirmTf.obscureText, isTrue);

    await tester.tap(pwdField);
    await tester.pump();
    expect(find.text('Recommended Password'), findsNothing);
    expect(find.text('Choose your own'), findsNothing);
    expect(calls.where((c) => c.contains('/password/recommend')), isEmpty);

    await tester.enterText(pwdField, 'WargaSiaga#91');
    await tester.pump();
    expect(PasswordChecklistState.evaluate(tester.widget<TextField>(pwdField).controller!.text).isComplete, isTrue);
    final minDot = tester.widget<Container>(find.byKey(const Key('pwd_dot_min_8_karakter')));
    expect((minDot.decoration! as BoxDecoration).color, const Color(0xFF4ADE80));

    auth.dispose();
    api.dispose();
  });

  test('Sign In reports backend timeout cleanly without blaming user credentials', () async {
    final api = ApiClient(client: MockClient((_) async => throw TimeoutException('timed out')));
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    final outcome = await performSignInWithOtpSupport(
      sessionService: auth, username: 'wahibjosh', password: 'joshwahib', phone: '',
    );
    expect(outcome.error, startsWith('Login gagal.'));
    expect(outcome.error, contains('server backend'));
    auth.dispose();
    api.dispose();
  });

  testWidgets('Forgot Password controlled RESEND=False flow transitions to Choose New Password & Sign In', (tester) async {
    final calls = <String>[];
    final api = _resetMockApi(calls);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);

    await tester.pumpWidget(MaterialApp(home: AuthScreen(authSession: auth, initialStep: AuthStep.signIn, onAuthenticated: () {})));

    await tester.enterText(find.byType(TextField).at(1), 'RahasiaLama9!');
    await tester.tap(find.text('Sign Up').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.widget<TextField>(find.byType(TextField).at(2)).controller!.text, isEmpty);
    await tester.tap(find.text('Sign in').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Forgot Password?'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    await tester.enterText(find.byType(TextField).first, 'warga@commensys.id');
    await tester.pump();
    await tester.tap(find.widgetWithText(AuthActionButton, 'Kirim Link Reset'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(find.text('Check your Email'), findsOneWidget);
    expect(find.byKey(const Key('otp_native_input')), findsNothing);
    expect(find.textContaining('warga@commensys.id'), findsOneWidget);
    expect(find.byKey(const Key('reset_magic_link_local_btn')), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Forgot Password'), findsOneWidget);

    await tester.tap(find.widgetWithText(AuthActionButton, 'Kirim Link Reset'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('reset_magic_link_local_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(find.text('Change Password'), findsOneWidget);
    expect(find.text('Recommended Password'), findsNothing);
    expect(find.text('Choose your own'), findsNothing);

    await tester.enterText(find.byType(TextField).at(0), 'SandiBaruKuat!9');
    await tester.enterText(find.byType(TextField).at(1), 'SandiBaruKuat!9');
    await tester.pump();
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    expect(tester.widget<Widget>(find.byKey(const Key('pwd_req_min_8_karakter'))), isA<Row>());
    expect(find.descendant(of: find.byType(PasswordRequirementsGrid), matching: find.byType(Container)), findsNWidgets(4));
    final minDot = tester.widget<Container>(find.byKey(const Key('pwd_dot_min_8_karakter')));
    final minDotDec = minDot.decoration! as BoxDecoration;
    expect(minDotDec.shape, BoxShape.circle);
    expect(minDotDec.color, const Color(0xFF4ADE80));
    expect(minDotDec.border, isNull);
    await tester.tap(find.widgetWithText(AuthActionButton, 'Done'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));

    expect(find.text('Sign in'), findsNWidgets(2));
    final changedText = tester.widget<Text>(find.text('Password has been changed'));
    expect(changedText.style?.fontFamily, 'Arial');
    expect(changedText.style?.fontWeight, FontWeight.w400);
    expect(tester.widget<TextField>(find.byType(TextField).at(0)).controller!.text, 'warga@commensys.id');
    expect(tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text, isEmpty);
    expect(calls, containsAll(['POST /api/auth/password/reset-request', 'POST /api/auth/password/reset']));

    auth.dispose();
    api.dispose();
  });

  testWidgets('VerifyCurrentPassword offers Forgot Password fallback and converges to Change Password', (tester) async {
    final calls = <String>[];
    final api = _resetMockApi(calls);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);

    await tester.pumpWidget(MaterialApp(home: AuthScreen(authSession: auth, initialStep: AuthStep.verifyCurrentPassword, onAuthenticated: () {})));
    expect(find.text('Change Password'), findsOneWidget);
    expect(find.byKey(const Key('verify_current_pwd_input')), findsOneWidget);
    expect(find.byKey(const Key('verify_current_forgot_pwd_btn')), findsOneWidget);

    await tester.tap(find.byKey(const Key('verify_current_forgot_pwd_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(find.text('Forgot Password'), findsOneWidget);

    auth.beginInAppChangePassword();
    expect(auth.changePasswordFlow.value, isTrue);
    auth.exitInAppChangePassword();
    expect(auth.changePasswordFlow.value, isFalse);

    auth.dispose();
    api.dispose();
  });

  testWidgets('Narrow 320px phone OTP renders zero overflow & strict validators enforce email/upper', (tester) async {
    expect(validateStrictEmail('bad..email@commensys.id'), isNotNull);
    expect(validateStrictEmail('a@b.c'), isNotNull);
    expect(validateSignUpInputs(username: 'warga', phone: '08123456', email: 'a@b.id', password: 'password1!', confirmPassword: 'password1!'), contains('huruf besar'));

    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(home: AuthScreen(authSession: null, initialStep: AuthStep.checkEmail, onAuthenticated: () {})));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Local/Resend-fallback OTP renders subtle hint button while real Resend hides it, and SignUp surfaces API details', (tester) async {
    var autoClicked = false;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AuthOtpView(
      email: 'reinathan@gmail.com', otpCode: '', isOtpVerified: false, isEmailAuthEnabled: false,
      devOtpHint: '654321', cursorBlinkAnimation: const AlwaysStoppedAnimation(1.0),
      onOtpDigit: (d) { if (d == 'auto') autoClicked = true; }, onOtpBackspace: () {}, onResendOtp: () {},
    ))));
    expect(find.byKey(const Key('otp_local_dev_hint_btn')), findsOneWidget);
    expect(find.textContaining('654321'), findsOneWidget);
    await tester.tap(find.byKey(const Key('otp_local_dev_hint_btn')));
    expect(autoClicked, isTrue);

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AuthOtpView(
      email: 'reinathan@gmail.com', otpCode: '', isOtpVerified: false, isEmailAuthEnabled: true,
      devOtpHint: '654321', cursorBlinkAnimation: const AlwaysStoppedAnimation(1.0),
      onOtpDigit: (_) {}, onOtpBackspace: () {}, onResendOtp: () {},
    ))));
    expect(find.byKey(const Key('otp_local_dev_hint_btn')), findsNothing);

    final dupApi = ApiClient(client: MockClient((_) async => http.Response(jsonEncode({'detail': 'Email is already registered.'}), 409)));
    final dupAuth = AuthSessionService(api: dupApi, inMemoryOnly: true);
    final res = await performSignUpWithMeta(sessionService: dupAuth, username: 'Reinathan', phone: '+62818181', email: 'reinathan@gmail.com', password: 'Password99!');
    expect(res.error, 'Pendaftaran gagal. Email sudah terdaftar.');
    dupAuth.dispose();
    dupApi.dispose();
  });

  testWidgets('SignUp -> Check your Email accepts 676767 OTP bypass cleanly without mangling digits', (tester) async {
    var verifiedCode = '';
    var authed = false;
    final api = ApiClient(client: MockClient((req) async {
      if (req.url.path == '/api/auth/register') {
        return http.Response(jsonEncode({'status': 'otp_required', 'challenge_id': 'chl_676767', 'email': 'warga67@test.id', 'email_auth_enabled': false}), 201);
      }
      if (req.url.path == '/api/auth/verify-otp') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        verifiedCode = '${body['otp_code'] ?? ''}';
        return http.Response(jsonEncode({
          'access_token': 'tok-67', 'token_type': 'bearer',
          'user': {'id': 'u_67', 'username': 'warga67', 'display_name': 'Warga 67', 'role': 'reporter', 'verified': true},
          'survey': {'survey_completed': false},
        }), 200);
      }
      return http.Response('{}', 200);
    }));
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    await tester.pumpWidget(MaterialApp(home: AuthScreen(authSession: auth, initialStep: AuthStep.signUp, onAuthenticated: () => authed = true)));
    await tester.pump(const Duration(milliseconds: 100));

    await tester.enterText(find.byType(TextField).at(0), 'warga67');
    await tester.enterText(find.byType(TextField).at(1), 'warga67@test.id');
    await tester.enterText(find.byType(TextField).at(2), 'SiagaKuat#91');
    await tester.enterText(find.byType(TextField).at(3), 'SiagaKuat#91');
    await tester.pump();
    await tester.tap(find.widgetWithText(AuthActionButton, 'Sign Up'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byKey(const Key('otp_native_input')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('otp_native_input')), '676767');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(verifiedCode, '676767');
    expect(authed, isTrue);
    auth.dispose();
    api.dispose();
  });

  test('performVerifyCurrentPassword and performRequestOtp distinguish 401 vs 503/timeout and log handled errors', () async {
    clearHandledErrorLogForTests();
    var mode = 401;
    final api = ApiClient(client: MockClient((req) async {
      if (req.url.path == '/api/auth/login') {
        return http.Response(jsonEncode({
          'access_token': 'tok-pwd', 'token_type': 'bearer',
          'user': {'id': 'u-pwd', 'username': 'wargapwd', 'display_name': 'Warga', 'role': 'reporter', 'verified': true},
        }), 200);
      }
      if (mode == 408) throw TimeoutException('otp timeout');
      if (mode == 503) return http.Response(jsonEncode({'detail': 'Layanan verifikasi sedang sibuk'}), 503);
      return http.Response(jsonEncode({'detail': 'Wrong password'}), 401);
    }));
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    await auth.signIn(username: 'wargapwd', password: 'Password1!');
    addTearDown(() { auth.dispose(); api.dispose(); });

    final badPwd = await performVerifyCurrentPassword(sessionService: auth, currentPassword: 'wrong');
    expect(badPwd.error, 'Kata sandi saat ini salah.');

    mode = 503;
    final serverErr = await performVerifyCurrentPassword(sessionService: auth, currentPassword: 'right');
    expect(serverErr.error, isNot('Kata sandi saat ini salah.'));
    expect(serverErr.error, contains('Layanan verifikasi'));

    mode = 408;
    final otpTimeout = await performRequestOtp(sessionService: auth, identifier: 'warga@commensys.id');
    expect(otpTimeout.error, isNotNull);
    expect(recentHandledErrors.any((e) => e.area == 'PwdVerifyCur'), isTrue);
    expect(recentHandledErrors.any((e) => e.area == 'AuthOtpRequest'), isTrue);
  });
}
