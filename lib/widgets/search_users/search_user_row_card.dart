import 'package:flutter/material.dart';

import '../profile/commensys_avatar.dart';
import '../sos/home/ticket_pile/ticket_reporter_profile_data.dart';

/// CAD Find User-inspired row card for encountered users, strictly without a right chevron arrow.
class SearchUserRowCard extends StatelessWidget {
  final TicketReporterProfileData user;
  final VoidCallback onTap;

  const SearchUserRowCard({super.key, required this.user, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final uid = user.userId ?? user.identityKey;
    return Semantics(
      button: true,
      label: 'Lihat profil ${user.displayName}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('search_user_row_$uid'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          hoverColor: const Color(0x16FFFFFF),
          splashColor: const Color(0x24FFFFFF),
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                CommensysAvatar(
                  avatarData: user.avatarData,
                  identityKey: user.identityKey,
                  avatarColorHex: user.avatarColor,
                  size: 38,
                  borderWidth: 1.5,
                  borderColor: const Color(0x88FFFFFF),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    user.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Arial',
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
