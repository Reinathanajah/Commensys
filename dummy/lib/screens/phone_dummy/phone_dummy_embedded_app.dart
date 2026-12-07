import 'package:commencys/app_shell.dart';
import 'package:commencys/screens/auth_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:flutter/material.dart';

/// Real live Commensys App surface mounted inside the isolated Phone Dummy emulator with OS Home gesture bar.
class PhoneDummyEmbeddedApp extends StatelessWidget {
  final Widget statusBar;
  final Listenable liveListenable;
  final ApiClient? api;
  final CoordinationSocket? socket;
  final AuthSessionService? authSession;
  final LiveLocationController? liveLocation;
  final VoidCallback onReturnHome;
  final VoidCallback onAuthStateChanged;

  const PhoneDummyEmbeddedApp({
    super.key,
    required this.statusBar,
    required this.liveListenable,
    this.api,
    this.socket,
    this.authSession,
    this.liveLocation,
    required this.onReturnHome,
    required this.onAuthStateChanged,
  });

  @override
  Widget build(BuildContext context) {
    final auth = authSession;
    return Container(
      key: const Key('phone_dummy_embedded_app_surface'),
      color: const Color(0xFF0A1938),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
              child: statusBar,
            ),
            Expanded(
              child: ListenableBuilder(
                listenable: liveListenable,
                builder: (_, __) {
                  if (auth != null && !auth.isAuthenticated) {
                    return AuthScreen(
                      authSession: auth,
                      initialStep: AuthStep.signIn,
                      onAuthenticated: onAuthStateChanged,
                    );
                  }
                  return AppShell(
                    api: api,
                    socket: socket,
                    authSession: auth,
                    liveLocation: liveLocation,
                    onSignedOut: onAuthStateChanged,
                  );
                },
              ),
            ),
            GestureDetector(
              key: const Key('phone_dummy_home_gesture_bar'),
              behavior: HitTestBehavior.opaque,
              onTap: onReturnHome,
              onVerticalDragEnd: (details) {
                if ((details.primaryVelocity ?? 0) < -180) onReturnHome();
              },
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 8),
                color: const Color(0xFF071124),
                alignment: Alignment.center,
                child: Container(
                  width: 112,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xB3FFFFFF),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
