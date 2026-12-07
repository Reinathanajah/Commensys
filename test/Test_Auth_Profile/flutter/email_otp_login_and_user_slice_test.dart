import 'package:commencys/screens/auth_screen.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/widgets/auth/auth_form_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../Test_Support/flutter/auth_report_fakes.dart';

void main() {
  testWidgets(
    'AuthScreen starts without hardcoded credentials and supports Login with Email OTP + Resend + full User slice',
    (tester) async {
      final state = <String, dynamic>{
        'nextLoginOtp': '482910',
        'resendOtp': '639104',
      };
      final api = buildStatefulFakeApi(state);
      final auth = AuthSessionService(api: api, inMemoryOnly: true);
      var authed = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: AuthScreen(
            authSession: auth,
            initialStep: AuthStep.signIn,
            onAuthenticated: () => authed += 1,
          ),
        ),
      );

      // 1. Default form has NO hardcoded creds, NO Email OTP checkbox, and NO Pelapor/Relawan chips
      final fields = find.byType(TextField);
      expect(
        (tester.widget<TextField>(fields.at(0)).controller?.text ?? ''),
        isEmpty,
      );
      expect(
        (tester.widget<TextField>(fields.at(1)).controller?.text ?? ''),
        isEmpty,
      );
      expect(find.byType(Checkbox), findsNothing);
      expect(find.text('Verifikasi OTP via Email'), findsNothing);
      expect(find.text('Pelapor'), findsNothing);
      expect(find.text('Relawan'), findsNothing);
      expect(find.text('Pelapor (wahibjosh)'), findsNothing);

      // 2. Policy-enforced Email OTP login flow (initialRequireEmailOtpOnSignIn / AUTH_LOGIN_EMAIL_OTP)
      await tester.pumpWidget(
        MaterialApp(
          home: AuthScreen(
            key: const ValueKey('otp_enforced_sign_in'),
            authSession: auth,
            initialStep: AuthStep.signIn,
            initialRequireEmailOtpOnSignIn: true,
            onAuthenticated: () => authed += 1,
          ),
        ),
      );
      await tester.pump();
      await tester.enterText(fields.at(0), 'wahibjosh');
      await tester.enterText(fields.at(1), 'joshwahib');
      await tester.pump();

      await tester.tap(find.widgetWithText(AuthActionButton, 'Sign in'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Transitions to Email OTP check screen instead of authenticating directly
      expect(authed, 0);
      expect(find.text('Check your Email'), findsOneWidget);
      expect(state['calls'], contains('POST /api/auth/login'));

      // 3. Tap "Kirim Ulang" to call real POST /api/auth/request-otp
      await tester.tap(find.text('Kirim Ulang'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(state['calls'], contains('POST /api/auth/request-otp'));

      // 4. Enter the resent 6-digit OTP '639104' via native OTP input -> completes login & parses full User attributes
      await tester.enterText(find.byKey(const Key('otp_native_input')), '639104');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(authed, 1);
      final session = auth.currentSession;
      expect(session, isNotNull);
      expect(session!.accessToken, 'jwt.login.otp');
      expect(session.username, 'wahibjosh');
      expect(session.isProtected, isTrue);
      expect(session.isDummy, isFalse);
      expect(session.initialLat, closeTo(-6.362, 0.0001));
      expect(session.initialLng, closeTo(106.824, 0.0001));
      expect(session.createdAt, '2026-11-14T00:00:00Z');
      expect(session.updatedAt, '2026-11-14T01:00:00Z');

      auth.dispose();
      api.dispose();
    },
  );
}
