import 'package:flutter/material.dart';

import '../../models/directory_member.dart';
import '../profile/commensys_avatar.dart';

/// Circular avatar with online/offline status dot for community members.
class DirectoryAvatarBadge extends StatelessWidget {
  final DirectoryMember member;

  const DirectoryAvatarBadge({super.key, required this.member});

  @override
  Widget build(BuildContext context) {
    final online = member.isOnline;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        CommensysAvatar(
          avatarData: member.avatarData,
          identityKey: member.id.isNotEmpty ? member.id : member.username,
          avatarColorHex: member.avatarColor,
          size: 34,
          borderWidth: 1.5,
          borderColor: online ? const Color(0xFF1D4ED8) : const Color(0xFFCBD5E1),
        ),
        Positioned(
          right: -1,
          bottom: -1,
          child: Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: online ? const Color(0xFF15803D) : const Color(0xFF94A3B8),
              border: Border.all(color: Colors.white, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}
