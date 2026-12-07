import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../../services/auth_session_service.dart';
import '../../services/reporter_coherence_controller.dart';
import '../../theme/app_tokens.dart';
import '../profile/beveled_interest_chips.dart';
import '../profile/profile_motion.dart';
import '../profile/profile_ui_kit.dart';
import '../profile/social_media_logo_row.dart';
import 'account_modal/sos_account_footer.dart';
import 'account_modal/sos_account_rows.dart';

/// Profile account overlay blending Commensys, Kalceria avatar crest, and 5.jpeg Personal Info card.
class SosAccountModal extends StatelessWidget {
  final VoidCallback onBack;
  final VoidCallback? onSignOut, onEditProfile;
  final AuthSessionService? authSession;
  final ReporterCoherenceController? coherence;
  final List<Incident>? incidents;

  const SosAccountModal({
    super.key,
    required this.onBack,
    this.onSignOut,
    this.onEditProfile,
    this.authSession,
    this.coherence,
    this.incidents,
  });

  @override
  Widget build(BuildContext context) {
    final session = authSession?.currentSession;
    final profession = (session?.profession ?? '').trim();
    final interest = (session?.interestText ?? '').trim();
    final identityKey = (session?.userId ?? '').isNotEmpty ? session!.userId : session?.username;
    final joinedLabel = formatIndonesianDate(session?.createdAt);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        const Center(
          child: Text('My Account', style: TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
        ),
        const SizedBox(height: 14),
        ProfileGenieReveal(
          order: 0,
          child: Center(
            child: Column(
              children: [
                buildSosAccountAvatar(session?.avatarData, identityKey: identityKey, avatarColorHex: session?.avatarColor),
                const SizedBox(height: 8),
                Text(
                  '@${session?.username ?? 'guest'}',
                  style: const TextStyle(fontFamily: 'Arial', color: AppTokens.badgeIceTint, fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        ProfileGenieReveal(
          order: 1,
          child: ProfileStructuredCard(
            title: 'Personal Info',
            headerIcon: Icons.person_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: SocialMediaLogoRow(
                    linkedin: session?.linkedin,
                    instagram: session?.instagram,
                    facebook: session?.facebook,
                    iconSize: 25,
                    spacing: 10,
                    alignment: MainAxisAlignment.start,
                  ),
                ),
                const SizedBox(height: 4),
                SosAccountInfoRow(label: 'Display Name', value: session?.displayName ?? 'Tamu', icon: Icons.badge_rounded),
                SosAccountInfoRow(label: 'Username', value: session?.username ?? 'guest', icon: Icons.alternate_email_rounded),
                SosAccountInfoRow(label: 'User ID', value: session?.userId ?? '-', isMono: true, icon: Icons.tag_rounded),
                SosAccountInfoRow(label: 'Profesi', value: profession.isNotEmpty ? profession : '-', icon: Icons.work_rounded),
                SosAccountInfoRow(
                  label: 'Minat',
                  value: interest.isNotEmpty ? interest : '-',
                  valueWidget: BeveledInterestChips.fromText(text: interest, emptyLabel: '-'),
                  icon: Icons.favorite_rounded,
                ),
                SosAccountInfoRow(label: 'Email', value: session?.email ?? '-', icon: Icons.email_rounded),
                SosAccountInfoRow(label: 'Joined in', value: joinedLabel, icon: Icons.calendar_today_rounded, showDivider: false),
              ],
            ),
          ),
        ),
        SosAccountFooterSection(onBack: onBack, onSignOut: onSignOut, onEditProfile: onEditProfile),
      ],
    );
  }
}
