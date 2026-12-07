import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session_service.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/profile/commensys_avatar.dart';
import '../../widgets/profile/profile_ui_kit.dart';
import 'settings_personal_info_card.dart';

/// Floating profile crest over Settings backdrop + consolidated Personal Info card.
class SettingsProfileCard extends StatelessWidget {
  final AuthSessionService? authSession;
  final ApiClient? api;
  final VoidCallback onEditProfile;
  final VoidCallback? onSignedOut;

  const SettingsProfileCard({
    super.key,
    required this.authSession,
    required this.onEditProfile,
    this.api,
    this.onSignedOut,
  });

  @override
  Widget build(BuildContext context) {
    final service = authSession;
    if (service == null) return const SizedBox.shrink();
    return ValueListenableBuilder<AuthSession?>(
      valueListenable: service.sessionListenable,
      builder: (context, session, _) {
        if (session == null) return const SizedBox.shrink();
        final identityKey = session.userId.isNotEmpty ? session.userId : session.username;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 18),
              child: Column(
                children: [
                  Semantics(
                    button: true,
                    label: 'Edit Foto Profil',
                    child: InkWell(
                      key: const Key('settings_avatar_edit_btn'),
                      onTap: onEditProfile,
                      borderRadius: BorderRadius.circular(48),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            CommensysAvatar(
                              avatarData: session.avatarData,
                              identityKey: identityKey,
                              avatarColorHex: session.avatarColor,
                              size: 76,
                              borderWidth: 0,
                              backgroundColor: Colors.white,
                              iconColor: AppTokens.royalBlueAccent,
                            ),
                            const Positioned(
                              right: -4,
                              bottom: -4,
                              child: ProfileSolidIconBadge(
                                icon: Icons.edit_rounded,
                                tileColor: AppTokens.royalBlueAccent,
                                size: 28,
                                iconSize: 14,
                                circle: true,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    session.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800),
                  ),
                ],
              ),
            ),
            SettingsPersonalInfoCard(
              service: service,
              session: session,
              onSignedOut: onSignedOut,
            ),
          ],
        );
      },
    );
  }
}
