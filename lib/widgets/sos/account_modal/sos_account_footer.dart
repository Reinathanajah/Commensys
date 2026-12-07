import 'package:flutter/material.dart';

import '../../../theme/app_tokens.dart';
import '../../profile/profile_motion.dart';
import '../../profile/profile_ui_kit.dart';

class SosAccountFooterSection extends StatelessWidget {
  final VoidCallback onBack;
  final VoidCallback? onSignOut;
  final VoidCallback? onEditProfile;

  const SosAccountFooterSection({super.key, required this.onBack, this.onSignOut, this.onEditProfile});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 14),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          ProfilePressFeedback(
            child: ProfileSolidActionPill(
              icon: Icons.arrow_back_rounded,
              label: 'Back',
              onPressed: onBack,
              backgroundColor: AppTokens.navyCanvasMid,
            ),
          ),
          if (onEditProfile != null)
            ProfilePressFeedback(
              child: ProfileSolidActionPill(
                icon: Icons.edit_rounded,
                label: 'Edit',
                onPressed: onEditProfile!,
                backgroundColor: AppTokens.royalBlueAccent,
              ),
            ),
          ProfilePressFeedback(
            child: ProfileSolidActionPill(
              icon: Icons.logout_rounded,
              label: 'Log Out',
              onPressed: () {
                onBack();
                onSignOut?.call();
              },
              backgroundColor: AppTokens.p1Fill,
            ),
          ),
        ],
      ),
    );
  }
}
