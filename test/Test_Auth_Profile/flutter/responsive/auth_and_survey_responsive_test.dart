import 'package:commencys/screens/auth_screen.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/shell/post_auth_greeting_curtain.dart';
import 'package:commencys/widgets/auth/choose_username_view.dart';
import 'package:commencys/widgets/survey/in_app_survey_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'device_family_matrix.dart';

void main() {
  testWidgets('Auth & Survey views render overflow-free across 5 device families, keyboard-open, and 1.4x zoom', (tester) async {
    final (api, auth) = await buildResponsiveAuthFixture();
    final audit = ResponsiveAuditCollector();
    addTearDown(() { auth.dispose(); api.dispose(); resetDeviceProfile(tester); });

    final profiles = [...kFourPlusDeviceFamilies, kZoomedCompactPhone, kKeyboardOpenPhone];
    final steps = [
      ('welcome', AuthStep.welcome),
      ('signIn', AuthStep.signIn),
      ('signUp', AuthStep.signUp),
      ('checkEmail', AuthStep.checkEmail),
      ('forgotPassword', AuthStep.forgotPassword),
      ('chooseNewPassword', AuthStep.chooseNewPassword),
    ];

    for (final profile in profiles) {
      await configureDeviceProfile(tester, profile);
      for (final (stepName, step) in steps) {
        final ctx = 'AuthScreen($stepName)@${profile.name}';
        await tester.pumpWidget(wrapWithProfile(
          profile,
          AuthScreen(key: ValueKey('${profile.name}_$stepName'), authSession: auth, initialStep: step, onAuthenticated: () {}),
        ));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 420));
        audit.recordFlutterErrors(tester, ctx);

        if (step == AuthStep.welcome) {
          audit.checkInsideViewportWidth(tester, find.widgetWithText(ElevatedButton, 'Login'), profile, ctx, label: 'Welcome Login');
          audit.checkTapTargetAtLeast44(tester, find.widgetWithText(ElevatedButton, 'Login'), ctx, label: 'Welcome Login');
          audit.checkTapTargetAtLeast44(tester, find.widgetWithText(OutlinedButton, 'Register'), ctx, label: 'Welcome Register');
        }
        if (step == AuthStep.signUp) {
          await tester.ensureVisible(find.byType(TextField).at(3));
          await tester.tap(find.byType(TextField).at(3));
          await tester.pump();
          audit.recordFlutterErrors(tester, '$ctx+pwdPanel');
        }
        if (step == AuthStep.checkEmail) {
          audit.checkInsideViewportWidth(tester, find.widgetWithText(TextButton, 'Kirim Ulang'), profile, ctx, label: 'OTP Kirim Ulang');
          audit.checkTapTargetAtLeast44(tester, find.widgetWithText(TextButton, 'Kirim Ulang'), ctx, label: 'OTP Kirim Ulang');
        }
      }

      await tester.pumpWidget(wrapWithProfile(
        profile,
        ChooseUsernameView(key: ValueKey('choose_user_${profile.name}'), authSession: auth, onCompleted: () {}),
      ));
      await tester.pump();
      audit.recordFlutterErrors(tester, 'ChooseUsername@${profile.name}');
      audit.checkInsideViewportWidth(tester, find.byKey(const Key('choose-username-submit-btn')), profile, 'ChooseUsername@${profile.name}', label: 'Choose Username Submit');
      audit.checkTapTargetAtLeast44(tester, find.byKey(const Key('choose-username-submit-btn')), 'ChooseUsername@${profile.name}', label: 'Choose Username Submit');

      await tester.pumpWidget(wrapWithProfile(
        profile,
        PostAuthGreetingCurtain(key: ValueKey('greet_${profile.name}'), entryOrigin: AuthEntryOrigin.register, displayName: 'Alexander Budi Santoso', onFinished: () {}),
      ));
      await tester.pump(const Duration(milliseconds: 1400));
      audit.recordFlutterErrors(tester, 'Greeting@${profile.name}');

      await tester.pumpWidget(wrapWithProfile(
        profile,
        Scaffold(body: Center(child: InAppSurveyDialog(key: ValueKey('survey_${profile.name}'), authSession: auth))),
      ));
      await tester.pumpAndSettle();
      audit.recordFlutterErrors(tester, 'Survey0@${profile.name}');
      audit.checkTapTargetAtLeast44(tester, find.byKey(const Key('survey-primary-btn')), 'Survey0@${profile.name}', label: 'Survey primary');

      await tester.enterText(find.byKey(const Key('survey-profession-input')), 'Dokter');
      await tester.tap(find.byKey(const Key('survey-primary-btn')));
      await tester.pumpAndSettle();
      audit.recordFlutterErrors(tester, 'Survey1@${profile.name}');
    }

    expect(audit.failures, isEmpty, reason: audit.failures.join('\n'));
  });
}
