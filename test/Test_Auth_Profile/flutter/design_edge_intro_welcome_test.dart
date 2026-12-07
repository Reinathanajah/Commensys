import 'dart:convert';

import 'package:commencys/main.dart';
import 'package:commencys/screens/auth/auth_input_security.dart';
import 'package:commencys/screens/auth_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/shell/post_auth_greeting_curtain.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:commencys/widgets/auth/auth_form_widgets.dart';
import 'package:commencys/widgets/auth/auth_otp_view.dart';
import 'package:commencys/widgets/survey/in_app_survey_dialog.dart';
import 'package:commencys/widgets/survey/survey_option_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

(ApiClient, AuthSessionService) _mockAuth({VoidCallback? onRequest}) {
  final api = ApiClient(
    client: MockClient((_) async {
      onRequest?.call();
      return http.Response('{}', 200);
    }),
  );
  return (api, AuthSessionService(api: api, inMemoryOnly: true));
}

void main() {
  testWidgets('Splash starts pure white without logo/spinner and enters Welcome', (
    tester,
  ) async {
    final (api, auth) = _mockAuth();
    await tester.pumpWidget(
      MaterialApp(home: AuthScreen(authSession: auth, onAuthenticated: () {})),
    );

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
    expect(scaffold.backgroundColor, Colors.white);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(Image), findsNothing);
    expect(find.textContaining('Mamasuka'), findsNothing);

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1700));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    expect(find.text('Welcome to Commensys'), findsOneWidget);
    expect(find.text('Login'), findsOneWidget);
    expect(find.text('Register'), findsOneWidget);

    auth.dispose();
    api.dispose();
  });

  testWidgets('Welcome typography, middle-top placement, and form switching', (
    tester,
  ) async {
    final (api, auth) = _mockAuth();
    await tester.pumpWidget(
      MaterialApp(
        home: AuthScreen(
          authSession: auth,
          initialStep: AuthStep.welcome,
          onAuthenticated: () {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    final welcomeText = tester.widget<Text>(
      find.byWidgetPredicate(
        (w) => w is Text && w.textSpan?.toPlainText() == 'Welcome to Commensys',
      ),
    );
    final rootSpan = welcomeText.textSpan! as TextSpan;
    final children = rootSpan.children!.whereType<TextSpan>().toList();
    expect(rootSpan.style?.fontFamily, 'Arial');
    expect(children[0].text, 'Welcome to ');
    expect(children[0].style?.fontWeight, FontWeight.w400);
    expect(children[1].text, 'Commensys');
    expect(children[1].style?.fontWeight, FontWeight.w700);

    final screenH = tester.getSize(find.byType(Scaffold).first).height;
    expect(tester.getCenter(find.text('Welcome to Commensys')).dy, lessThan(screenH * 0.50));
    final loginBtn = find.widgetWithText(ElevatedButton, 'Login');
    final regBtn = find.widgetWithText(OutlinedButton, 'Register');
    expect(tester.getSize(loginBtn).height, greaterThanOrEqualTo(44));
    expect(tester.getSize(regBtn).height, greaterThanOrEqualTo(44));
    for (final banned in ['SeekJob', 'Google', 'LinkedIn', 'Facebook', '09:41']) {
      expect(find.textContaining(banned), findsNothing);
    }

    await tester.tap(find.text('Login'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('Sign in'), findsNWidgets(2));
    expect(find.byType(TextField), findsNWidgets(2));

    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('Welcome to Commensys'), findsOneWidget);

    await tester.tap(find.text('Register'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('Sign Up'), findsNWidgets(2));
    expect(find.byType(TextField), findsNWidgets(4));

    auth.dispose();
    api.dispose();
  });

  testWidgets('AuthInputSecurity blocks injection payloads without hitting API', (
    tester,
  ) async {
    expect(AuthInputSecurity.detectAuthFormThreat(username: '<script>alert(1)</script>'), isNotNull);
    expect(AuthInputSecurity.detectAuthFormThreat(username: "admin' OR '1'='1"), isNotNull);
    expect(AuthInputSecurity.detectAuthFormThreat(email: 'a@b.c; DROP TABLE users'), isNotNull);
    expect(AuthInputSecurity.detectAuthFormThreat(username: '__proto__.role'), isNotNull);
    expect(
      AuthInputSecurity.detectAuthFormThreat(username: 'warga_aman', phone: '081234567890', password: 'SandiKuat!99'),
      isNull,
    );

    var apiHits = 0;
    final (api, auth) = _mockAuth(onRequest: () => apiHits++);
    await tester.pumpWidget(
      MaterialApp(home: AuthScreen(authSession: auth, initialStep: AuthStep.signIn, onAuthenticated: () {})),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    await tester.enterText(find.byType(TextField).at(0), '<script>alert(1)</script>');
    await tester.enterText(find.byType(TextField).at(1), 'SandiKuat!99');
    await tester.tap(find.widgetWithText(AuthActionButton, 'Sign in'));
    await tester.pump();

    expect(find.textContaining('Input ditolak'), findsOneWidget);
    expect(apiHits, 0);

    auth.dispose();
    api.dispose();
  });

  testWidgets('PostAuthGreetingCurtain types Welcome Back / Welcome with Display Name, no blue line, and starts buffer strictly after last letter', (
    tester,
  ) async {
    var doneLogin = false;
    await tester.pumpWidget(
      MaterialApp(
        home: PostAuthGreetingCurtain(entryOrigin: AuthEntryOrigin.login, displayName: 'Wahib Josh', onFinished: () => doneLogin = true),
      ),
    );
    await tester.pump();
    // Phase 1: blank pure canvas with zero text and hidden unrotated buffer initially
    expect(tester.widget<Text>(find.byKey(const Key('post-auth-greeting-text'))).data, isEmpty);
    expect(tester.widget<Opacity>(find.byKey(const Key('post-auth-greeting-buffer'))).opacity, 0.0);
    // Horizontal blue line is completely removed
    expect(
      find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && ((w.decoration! as BoxDecoration).gradient != null)),
      findsNothing,
    );

    // Mid typewriter reveals partial prefix of 'Welcome Back, Wahib Josh' while buffer stays hidden & still
    await tester.pump(const Duration(milliseconds: 700));
    final midTxt = tester.widget<Text>(find.byKey(const Key('post-auth-greeting-text')));
    expect(midTxt.data!.isNotEmpty, isTrue);
    expect('Welcome Back, Wahib Josh'.startsWith(midTxt.data!), isTrue);
    expect(midTxt.data!.length, lessThan('Welcome Back, Wahib Josh'.length));
    expect(midTxt.style?.color, Colors.white);
    expect(midTxt.style?.fontWeight, FontWeight.w400);
    expect(midTxt.style?.fontFamily, 'Arial');
    expect(tester.widget<Opacity>(find.byKey(const Key('post-auth-greeting-buffer'))).opacity, 0.0);
    final midSpin = tester.widget<Transform>(
      find.ancestor(of: find.byType(CircularProgressIndicator), matching: find.byType(Transform)).first,
    );
    expect(midSpin.transform.getRotation().row0.x, 1.0);

    // After final letter lands (58% of 2200ms = 1276ms), buffer reveals and rotates before fade out
    await tester.pump(const Duration(milliseconds: 800));
    expect(tester.widget<Text>(find.byKey(const Key('post-auth-greeting-text'))).data, 'Welcome Back, Wahib Josh');
    expect(tester.widget<Opacity>(find.byKey(const Key('post-auth-greeting-buffer'))).opacity, greaterThan(0.0));
    final activeSpin = tester.widget<Transform>(
      find.ancestor(of: find.byType(CircularProgressIndicator), matching: find.byType(Transform)).first,
    );
    expect(activeSpin.transform.getRotation().row0.x, isNot(1.0));
    await tester.pump(const Duration(milliseconds: 850));
    expect(doneLogin, isTrue);

    // Register origin produces 'Welcome, <Display Name>'
    final api = ApiClient(
      client: MockClient((req) async {
        if (req.url.path == '/api/auth/register') {
          return http.Response(jsonEncode({'challenge_id': 'chl-1', 'dev_otp_hint': '123456'}), 201);
        }
        return http.Response(
          jsonEncode({
            'access_token': 'jwt.newreg',
            'user': {'id': 'u-reg', 'username': 'wargabaru', 'display_name': 'Warga Baru', 'role': 'reporter'},
            'survey': {'profession': 'Dokter', 'interest_text': 'Medis kaki', 'survey_completed': true, 'offer_opt_in': true},
          }),
          200,
        );
      }),
    );
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    await auth.register(username: 'wargabaru', phone: '+62811', email: 'warga@test.id', password: 'Password99!');
    await auth.verifyOtp(identifier: 'chl-1', otpCode: '123456');
    expect(auth.pendingEntryOrigin, AuthEntryOrigin.register);

    await tester.pumpWidget(CommencysApp(authSession: auth));
    await tester.pump();
    // Sign in path vs Register path origin tracking
    final sessionReg = auth.consumeAuthEntryOrigin();
    expect(sessionReg, AuthEntryOrigin.register);
    await tester.pumpWidget(
      MaterialApp(
        home: PostAuthGreetingCurtain(entryOrigin: AuthEntryOrigin.register, displayName: 'Warga Baru', onFinished: () {}),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1400));
    expect(tester.widget<Text>(find.byKey(const Key('post-auth-greeting-text'))).data, 'Welcome, Warga Baru');
    expect(tester.widget<Opacity>(find.byKey(const Key('post-auth-greeting-buffer'))).opacity, greaterThan(0.0));

    auth.dispose();
    api.dispose();
  });

  testWidgets('Wave 1/3 Modern Web Guidance: AutofillGroup, accessible borders, idle-stopped cursor & OTP keyboard', (tester) async {
    final (api, auth) = _mockAuth();
    addTearDown(() { auth.dispose(); api.dispose(); });

    await tester.pumpWidget(MaterialApp(home: AuthScreen(authSession: auth, initialStep: AuthStep.signIn, onAuthenticated: () {})));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(AutofillGroup), findsOneWidget);
    final userTf = tester.widget<TextField>(find.byType(TextField).first);
    expect(userTf.autofillHints, contains(AutofillHints.username));
    expect(userTf.autocorrect, isFalse);
    expect((userTf.decoration!.enabledBorder! as OutlineInputBorder).borderSide.color, AppTokens.controlBorder);

    // pumpAndSettle succeeds cleanly on SignIn because cursor blink ticker stays stopped outside OTP step.
    await tester.pumpAndSettle();

    final blinkCtrl = AnimationController(vsync: tester, duration: const Duration(milliseconds: 600));
    addTearDown(blinkCtrl.dispose);
    var otp = '';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => AuthOtpView(
            email: 'warga@commensys.id', otpCode: otp, isOtpVerified: false,
            cursorBlinkAnimation: blinkCtrl,
            onOtpDigit: (d) => setState(() => otp += d),
            onOtpBackspace: () => setState(() => otp = otp.isNotEmpty ? otp.substring(0, otp.length - 1) : ''),
            onResendOtp: () {},
          ),
        ),
      ),
    ));
    await tester.tap(find.byType(AuthOtpView));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit5);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit7);
    await tester.pump();
    expect(otp, '57');
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(otp, '5');
  });

  testWidgets('Commensys Intro stays gated over incomplete cold restore, Survey starts unselected, and Login/Register forms preserve independent state', (tester) async {
    final fakeStore = _FakeSecureStorage();
    final api = ApiClient(
      client: MockClient((req) async {
        if (req.url.path == '/api/auth/login') {
          return http.Response(jsonEncode({
            'access_token': 'jwt.incomplete',
            'user': {'id': 'u_inc', 'username': 'baru', 'display_name': 'Baru', 'role': 'reporter'},
            'survey': {'profession': 'Dokter', 'interest_text': '', 'survey_completed': false, 'offer_opt_in': true},
          }), 200);
        }
        return http.Response('{}', 200);
      }),
    );
    final auth = AuthSessionService(api: api, storage: fakeStore);
    addTearDown(() { auth.dispose(); api.dispose(); });

    // 1. Cold restore rejects incomplete onboarding session so app opens at Commensys Intro instead of Survey.
    await auth.signIn(username: 'baru', password: 'pw');
    expect(auth.currentSession?.shouldPromptSurvey, isTrue);
    final coldAuth = AuthSessionService(api: api, storage: fakeStore);
    addTearDown(coldAuth.dispose);
    expect(await coldAuth.restoreSession(), isNull);
    await tester.pumpWidget(CommencysApp(authSession: coldAuth));
    await tester.pump();
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.byType(InAppSurveyDialog), findsNothing);

    // 2. Active Survey on incomplete session never pre-selects any profession row.
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: InAppSurveyDialog(authSession: auth, isDialogRoute: false))));
    await tester.pumpAndSettle();
    for (final row in tester.widgetList<SurveyOptionRow>(find.byType(SurveyOptionRow))) {
      expect(row.selected, isFalse, reason: '${row.label} must not start pre-selected');
    }
    expect(tester.widget<TextField>(find.byKey(const Key('survey-profession-input'))).controller?.text, isEmpty);

    // 3. Login & Register forms preserve their independent inputs (without any phone field) across switches.
    await tester.pumpWidget(MaterialApp(home: AuthScreen(authSession: coldAuth, initialStep: AuthStep.signIn, onAuthenticated: () {})));
    await tester.pumpAndSettle();
    expect(find.text('No. Telp'), findsNothing);
    await tester.enterText(find.byType(TextField).at(0), 'rei_login');
    await tester.tap(find.text('Sign Up'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('sign_up_phone_field')), findsNothing);
    await tester.enterText(find.byType(TextField).at(0), 'Rei Daftar');
    await tester.enterText(find.byType(TextField).at(1), 'rei@daftar.id');

    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField).at(0)).controller?.text, 'rei_login');

    await tester.tap(find.text('Sign Up'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField).at(0)).controller?.text, 'Rei Daftar');
    expect(tester.widget<TextField>(find.byType(TextField).at(1)).controller?.text, 'rei@daftar.id');
  });

  testWidgets('CommensysApp never stalls indefinitely on white screen when storage hangs during bootstrap', (tester) async {
    await tester.pumpWidget(const CommencysApp(bootstrapTimeout: Duration(milliseconds: 600)));
    expect(find.byType(Scaffold), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump();
    expect(find.byType(AuthScreen), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1250));
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('Welcome to Commensys'), findsOneWidget);
  });
}

class _FakeSecureStorage implements FlutterSecureStorage {
  final Map<String, String> _data = {};
  @override
  Future<String?> read({required String key, AppleOptions? iOptions, AndroidOptions? aOptions, LinuxOptions? lOptions, WebOptions? webOptions, AppleOptions? mOptions, WindowsOptions? wOptions}) async => _data[key];
  @override
  Future<void> write({required String key, required String? value, AppleOptions? iOptions, AndroidOptions? aOptions, LinuxOptions? lOptions, WebOptions? webOptions, AppleOptions? mOptions, WindowsOptions? wOptions}) async {
    if (value == null) { _data.remove(key); } else { _data[key] = value; }
  }
  @override
  Future<void> delete({required String key, AppleOptions? iOptions, AndroidOptions? aOptions, LinuxOptions? lOptions, WebOptions? webOptions, AppleOptions? mOptions, WindowsOptions? wOptions}) async => _data.remove(key);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
