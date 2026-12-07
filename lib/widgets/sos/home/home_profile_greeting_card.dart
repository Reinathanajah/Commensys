import 'package:flutter/material.dart';

import '../../../theme/app_tokens.dart';
import '../../profile/commensys_avatar.dart';
import '../../profile/profile_motion.dart';
import '../../profile/social_media_logo_row.dart';
import 'home_ticket_entry.dart';

/// Centered boxless Homepage Segment 1 identity header (enlarged avatar, greeting, join date).
class HomeProfileGreetingCard extends StatelessWidget {
  final String displayName;
  final String identityKey;
  final String? avatarData;
  final String? avatarColorHex;
  final String? createdAt;
  final String? linkedin;
  final String? instagram;
  final String? facebook;
  final VoidCallback? onAccountTap;

  const HomeProfileGreetingCard({
    super.key,
    required this.displayName,
    required this.identityKey,
    this.avatarData,
    this.avatarColorHex,
    this.createdAt,
    this.linkedin,
    this.instagram,
    this.facebook,
    this.onAccountTap,
  });

  @override
  Widget build(BuildContext context) {
    final avatar = CommensysAvatar(
      avatarData: avatarData,
      identityKey: identityKey,
      avatarColorHex: avatarColorHex,
      size: 50.4,
      borderWidth: 2,
      borderColor: Colors.white,
    );
    return Padding(
      key: const Key('home_profile_greeting_card'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (onAccountTap != null)
            ProfilePressFeedback(
              child: Semantics(
                button: true,
                label: 'Akun',
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: const Key('home_profile_avatar_btn'),
                    onTap: onAccountTap,
                    customBorder: const CircleBorder(),
                    child: avatar,
                  ),
                ),
              ),
            )
          else
            avatar,
          const SizedBox(height: 10),
          Text(
            'Hi, $displayName',
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: 'Arial',
              fontFamilyFallback: AppTokens.fontStack,
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Joined in ${formatJoinedMonthLabel(createdAt)}',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: 'Arial',
              fontFamilyFallback: AppTokens.fontStack,
              color: Color(0xFFE2E8F0),
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 6),
          SocialMediaLogoRow(
            linkedin: linkedin,
            instagram: instagram,
            facebook: facebook,
            iconSize: 24,
            spacing: 10,
            onDarkBackground: true,
          ),
        ],
      ),
    );
  }
}
