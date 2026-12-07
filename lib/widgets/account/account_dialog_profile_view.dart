import 'package:flutter/material.dart';

import '../../services/auth_session_service.dart';
import '../../theme/app_tokens.dart';
import '../profile/commensys_avatar.dart';
import '../profile/profile_motion.dart';
import 'account_dialog_widgets.dart';

class AccountDialogProfileView extends StatelessWidget {
  final AuthSessionService? authSession;
  final VoidCallback onClose;
  final VoidCallback? onOpenReport;

  const AccountDialogProfileView({super.key, required this.authSession, required this.onClose, this.onOpenReport});

  @override
  Widget build(BuildContext context) {
    final session = authSession?.currentSession;
    final profession = (session?.profession ?? '').trim();
    final interest = (session?.interestText ?? '').trim();
    final identityKey = (session?.userId ?? '').isNotEmpty ? session!.userId : session?.username;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Expanded(
              child: Text(
                'Profil Pengguna',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(width: 8),
            ProfilePressFeedback(
              child: IconButton(
                onPressed: onClose,
                tooltip: 'Tutup',
                constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                style: IconButton.styleFrom(backgroundColor: AppTokens.royalBlueAccent, foregroundColor: Colors.white, shape: const CircleBorder()),
                icon: const Icon(Icons.close_rounded, color: Colors.white, size: 19),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        CommensysAvatar(
          avatarData: session?.avatarData, identityKey: identityKey, avatarColorHex: session?.avatarColor,
          size: 80, borderWidth: 2.5, borderColor: Colors.white,
        ),
        const SizedBox(height: 12),
        Text(
          session?.displayName ?? session?.username ?? 'Pengguna Commencys',
          style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 6),
        AccountVerifiedBadge(verified: session?.verified == true),
        const SizedBox(height: 16),
        AccountDialogInfoTile(label: 'Profesi', value: profession.isNotEmpty ? profession : 'Belum diatur', icon: Icons.work_rounded),
        const SizedBox(height: 8),
        AccountDialogInfoTile(label: 'Minat', value: interest.isNotEmpty ? interest : 'Belum diatur', icon: Icons.favorite_rounded),
        const SizedBox(height: 8),
        AccountDialogInfoTile(label: 'Email Sivitas', value: session?.email ?? 'Belum tercantum', icon: Icons.email_rounded),
      ],
    );
  }
}
