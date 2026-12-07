import 'package:flutter/material.dart';

import '../../services/auth_session_service.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/profile/profile_motion.dart';
import '../../widgets/profile/profile_ui_kit.dart';

class SettingsSessionCard extends StatelessWidget {
  final AuthSessionService? authSession;
  final VoidCallback? onSignedOut;

  const SettingsSessionCard({super.key, required this.authSession, this.onSignedOut});

  @override
  Widget build(BuildContext context) {
    final service = authSession;
    if (service == null) return const SizedBox.shrink();
    return ValueListenableBuilder<AuthSession?>(
      valueListenable: service.sessionListenable,
      builder: (context, session, _) {
        if (session == null) return const SizedBox.shrink();
        return ProfileStructuredCard(
          title: 'Account Info',
          headerIcon: Icons.verified_user_rounded,
          trailing: ProfilePressFeedback(
            child: ProfileSolidActionPill(
              icon: Icons.logout_rounded,
              label: 'Keluar',
              backgroundColor: AppTokens.p1Fill,
              onPressed: () async {
                await service.signOut();
                onSignedOut?.call();
              },
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                session.displayName,
                style: const TextStyle(fontFamily: 'Arial', color: Color(0xFF0F172A), fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              Text(
                '@${session.username} (${session.roleOrDefault})',
                style: const TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        );
      },
    );
  }
}
