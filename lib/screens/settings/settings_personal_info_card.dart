import 'package:flutter/material.dart';

import '../../services/auth_session_service.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/profile/beveled_interest_chips.dart';
import '../../widgets/profile/profile_ui_kit.dart';
import '../../widgets/profile/social_media_logo_row.dart';
import '../../widgets/sos/account_modal/sos_account_rows.dart';

/// White Personal Info card inside Settings with icon-only sign-out action and personal details.
class SettingsPersonalInfoCard extends StatelessWidget {
  final AuthSessionService service;
  final AuthSession session;
  final VoidCallback? onSignedOut;

  const SettingsPersonalInfoCard({
    super.key,
    required this.service,
    required this.session,
    this.onSignedOut,
  });

  @override
  Widget build(BuildContext context) {
    final prof = session.profession.trim();
    final interest = session.interestText.trim();
    return ProfileStructuredCard(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Personal Info',
                  style: TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 15, fontWeight: FontWeight.w800),
                ),
              ),
              IconButton(
                key: const Key('settings_sign_out_btn'),
                tooltip: 'Log out',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                onPressed: () async {
                  await service.signOut();
                  onSignedOut?.call();
                },
                icon: const Icon(Icons.logout_rounded, size: 20, color: Color(0xFFDC2626)),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Align(
            alignment: Alignment.centerLeft,
            child: SocialMediaLogoRow(
              linkedin: session.linkedin,
              instagram: session.instagram,
              facebook: session.facebook,
              iconSize: 25,
              spacing: 10,
              alignment: MainAxisAlignment.start,
            ),
          ),
          const SizedBox(height: 4),
          ProfileInfoRow(icon: Icons.work_rounded, label: 'Profesi', value: prof.isNotEmpty ? prof : 'Belum diatur', badgeColor: AppTokens.royalBlueAccent),
          ProfileInfoRow(
            icon: Icons.favorite_rounded,
            label: 'Minat',
            value: interest.isNotEmpty ? interest : 'Belum diatur',
            valueWidget: BeveledInterestChips.fromText(text: interest, emptyLabel: 'Belum diatur'),
            badgeColor: AppTokens.navyCanvasMid,
          ),
          ProfileInfoRow(icon: Icons.calendar_today_rounded, label: 'Joined in', value: formatIndonesianDate(session.createdAt), badgeColor: AppTokens.seaCanvasBottom, showDivider: false),
        ],
      ),
    );
  }
}
