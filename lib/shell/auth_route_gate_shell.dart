import 'package:flutter/material.dart';

import '../app_shell.dart';
import '../screens/auth/auth_magic_link_helper.dart';
import '../screens/auth_screen.dart';
import '../services/api_client.dart';
import '../services/auth_session_service.dart';
import '../theme/app_tokens.dart';
import '../widgets/auth/choose_username_view.dart';
import '../widgets/auth/widgets/commensys_canvas_backdrop.dart';
import '../widgets/survey/in_app_survey_dialog.dart';
import 'post_auth_greeting_curtain.dart';

/// Encapsulates auth gate, survey, display name setup, and greeting curtain around [AppShell].
class AuthRouteGateShell extends StatelessWidget {
  final bool initializing;
  final ApiClient api;
  final AuthSessionService authSession;
  final int initialTab;
  final bool openSurveyOnStart;
  final bool awaitingChooseUsername;
  final AuthEntryOrigin activeGreeting;
  final MagicResetLinkParams? initialMagicReset;
  final VoidCallback? onMagicResetHandled;
  final VoidCallback onAuthenticated;
  final VoidCallback onSignedOut;
  final VoidCallback onSurveyFinished;
  final VoidCallback? onChooseUsernameFinished;
  final VoidCallback onGreetingFinished;

  const AuthRouteGateShell({
    super.key,
    required this.initializing,
    required this.api,
    required this.authSession,
    required this.initialTab,
    required this.openSurveyOnStart,
    this.awaitingChooseUsername = false,
    required this.activeGreeting,
    this.initialMagicReset,
    this.onMagicResetHandled,
    required this.onAuthenticated,
    required this.onSignedOut,
    required this.onSurveyFinished,
    this.onChooseUsernameFinished,
    required this.onGreetingFinished,
  });

  @override
  Widget build(BuildContext context) {
    if (initializing) {
      return const Scaffold(backgroundColor: Colors.white);
    }
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    authSession.hasRouteGate = true;
    return AnimatedBuilder(
      animation: Listenable.merge([authSession.sessionListenable, authSession.changePasswordFlowListenable]),
      builder: (context, _) {
        final session = authSession.currentSession;
        final inPwdFlow = authSession.changePasswordFlow.value;
        final magicReset = initialMagicReset;
        if (session == null || inPwdFlow || magicReset != null) {
          return AuthScreen(
            key: ValueKey<bool>(inPwdFlow),
            authSession: authSession,
            initialStep: magicReset != null
                ? AuthStep.chooseNewPassword
                : (inPwdFlow ? AuthStep.verifyCurrentPassword : AuthStep.splash),
            initialResetToken: magicReset?.token,
            initialResetEmail: magicReset?.email,
            onMagicResetHandled: onMagicResetHandled,
            onAuthenticated: onAuthenticated,
          );
        }
        if (session.shouldPromptSurvey || openSurveyOnStart) {
          return Scaffold(
            backgroundColor: AppTokens.navyCanvasTop,
            body: CommensysCanvasBackdrop(
              child: SafeArea(
                child: Center(
                  child: InAppSurveyDialog(
                    key: const ValueKey('mandatory_in_app_survey'),
                    authSession: authSession,
                    mandatory: true,
                    isDialogRoute: false,
                    onCompleted: onSurveyFinished,
                  ),
                ),
              ),
            ),
          );
        }
        if (awaitingChooseUsername) {
          return ChooseUsernameView(
            key: const ValueKey('mandatory_choose_username'),
            authSession: authSession,
            onCompleted: onChooseUsernameFinished ?? () {},
          );
        }
        final app = AppShell(
          initialTab: initialTab,
          api: api,
          authSession: authSession,
          onSignedOut: onSignedOut,
          onSurveyFinished: onSurveyFinished,
          openSurveyOnStart: openSurveyOnStart,
        );
        final shellView = reducedMotion
            ? app
            : TweenAnimationBuilder<double>(
                key: const ValueKey('authed_app_shell_intro'),
                tween: Tween(begin: 0.0, end: 1.0),
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOutCubic,
                builder: (context, t, child) => Transform.translate(
                  offset: Offset((1.0 - t) * 24.0, 0),
                  child: Transform.scale(
                    scale: 0.985 + 0.015 * t,
                    child: Opacity(opacity: 0.72 + 0.28 * t, child: child),
                  ),
                ),
                child: app,
              );
        return Stack(
          children: [
            shellView,
            if (activeGreeting != AuthEntryOrigin.none)
              Positioned.fill(
                child: PostAuthGreetingCurtain(
                  entryOrigin: activeGreeting,
                  displayName: session.displayName.trim().isNotEmpty ? session.displayName.trim() : session.username.trim(),
                  onFinished: onGreetingFinished,
                ),
              ),
          ],
        );
      },
    );
  }
}
