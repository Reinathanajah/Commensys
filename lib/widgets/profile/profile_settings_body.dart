import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session_service.dart';
import '../../theme/app_tokens.dart';
import 'profile_app_toggles.dart';
import 'profile_avatar_editor.dart';
import 'profile_form_fields.dart';
import 'profile_motion.dart';
import 'profile_report_account_card.dart';
import 'profile_ui_kit.dart';
import 'sections/profile_danger_zone.dart';

/// Stateless layout body blending 50% Commensys, 35% Kalceria edit profile, & 15% 5.jpeg cards.
class ProfileSettingsBody extends StatelessWidget {
  final String? avatarData, profileError;
  final bool isSaving, isNotificationOn;
  final TextEditingController displayNameCtrl, professionCtrl, interestCtrl;
  final TextEditingController? phoneCtrl, linkedinCtrl, instagramCtrl, facebookCtrl;
  final VoidCallback onPickAvatar, onClearAvatar, onFieldChanged, onSaveProfile;
  final VoidCallback? onCropExistingAvatar;
  final VoidCallback onOpenChangePassword, onRequestDeleteAccount, onBack;
  final ValueChanged<bool> onNotificationToggled;
  final AuthSessionService? authSession;
  final ApiClient? api;

  const ProfileSettingsBody({
    super.key,
    required this.avatarData, required this.profileError, required this.isSaving,
    required this.isNotificationOn,
    required this.displayNameCtrl, this.phoneCtrl, required this.professionCtrl, required this.interestCtrl,
    this.linkedinCtrl, this.instagramCtrl, this.facebookCtrl,
    required this.onPickAvatar, required this.onClearAvatar, this.onCropExistingAvatar, required this.onFieldChanged, required this.onSaveProfile,
    required this.onOpenChangePassword, required this.onRequestDeleteAccount,
    required this.onNotificationToggled, required this.onBack,
    this.authSession, this.api,
  });

  @override
  Widget build(BuildContext context) {
    final session = authSession?.currentSession;
    final isMediaErr = profileError != null && (profileError!.startsWith('Foto ') || profileError!.startsWith('Crop '));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Edit Profile', style: TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
            ),
            ProfilePressFeedback(
              child: IconButton(
                key: const Key('edit_profile_close_btn'),
                onPressed: onBack,
                tooltip: 'Kembali',
                constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                style: IconButton.styleFrom(backgroundColor: Colors.transparent, foregroundColor: Colors.white),
                icon: const Icon(Icons.arrow_back_rounded, size: 22, color: Colors.white),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ProfileGenieReveal(
          order: 0,
          child: ProfileStructuredCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ProfileAvatarEditor(
                  avatarData: avatarData, username: session?.username,
                  identityKey: (session?.userId ?? '').isNotEmpty ? session!.userId : session?.username,
                  avatarColorHex: session?.avatarColor,
                  onPickAvatar: onPickAvatar, onClearAvatar: onClearAvatar, onCropExistingAvatar: onCropExistingAvatar,
                ),
                if (isMediaErr) ...[
                  const SizedBox(height: 10),
                  Semantics(
                    liveRegion: true,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFFECACA))),
                      child: Text(profileError!, style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFB91C1C), fontSize: 12, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                ProfileFormFields(
                  displayNameController: displayNameCtrl, phoneController: phoneCtrl,
                  linkedinController: linkedinCtrl, instagramController: instagramCtrl, facebookController: facebookCtrl,
                  immutableProfession: session?.profession ?? '', interestController: interestCtrl,
                  isSaving: isSaving, profileError: isMediaErr ? null : profileError, onFieldChanged: onFieldChanged, onSave: onSaveProfile,
                ),
              ],
            ),
          ),
        ),
        ProfileGenieReveal(
          order: 1,
          child: ProfileDangerZone(
            onOpenChangePassword: onOpenChangePassword,
            onRequestDeleteAccount: onRequestDeleteAccount,
          ),
        ),
        const SizedBox(height: 12),
        ProfileGenieReveal(
          order: 2,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppTokens.cardBorderSoft, width: 1.25),
              boxShadow: const [
                BoxShadow(color: AppTokens.navyCanvasMid, blurRadius: 0, offset: Offset(0, 3)),
                BoxShadow(color: Color(0x1C0A1938), blurRadius: 16, offset: Offset(0, 6)),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ProfileAppToggles(isNotificationOn: isNotificationOn, onNotificationToggled: onNotificationToggled),
                const Divider(color: AppTokens.badgeIceTint, height: 12),
                ProfileReportAccountCard(authSession: authSession, api: api),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}
