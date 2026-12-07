import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';
import '../profile/profile_ui_kit.dart';

class AccountDialogInfoTile extends StatelessWidget {
  final String label, value;
  final IconData icon;

  const AccountDialogInfoTile({super.key, required this.label, required this.value, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppTokens.navyCanvasMid,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          ProfileSolidIconBadge(icon: icon, tileColor: AppTokens.royalBlueAccent, size: 34, iconSize: 17),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.badgeIceTint, fontSize: 11, fontWeight: FontWeight.w600)),
                Text(value, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class AccountVerifiedBadge extends StatelessWidget {
  final bool verified;
  const AccountVerifiedBadge({super.key, required this.verified});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
      decoration: BoxDecoration(color: const Color(0xFF15803D), borderRadius: BorderRadius.circular(14)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.verified_rounded, color: Colors.white, size: 14),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              verified ? 'Akun Terverifikasi' : 'Sesi Lokal',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
