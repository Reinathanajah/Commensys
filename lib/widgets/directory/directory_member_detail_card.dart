import 'package:flutter/material.dart';

import '../../models/directory_member.dart';
import 'directory_member_badges.dart';

/// Expanded detail card showing bio, WhatsApp/IG tags, distance, and map focus CTA.
class DirectoryMemberDetailCard extends StatelessWidget {
  final DirectoryMember member;
  final ValueChanged<DirectoryMember>? onFocusMember;

  const DirectoryMemberDetailCard({
    super.key,
    required this.member,
    this.onFocusMember,
  });

  @override
  Widget build(BuildContext context) {
    final hasContacts =
        (member.phone ?? '').isNotEmpty || member.instagram.isNotEmpty || member.distanceM != null;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF6F8FA),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFD0D7DE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  member.displayName,
                  style: const TextStyle(color: Color(0xFF1F2328), fontSize: 12.5, fontWeight: FontWeight.w800),
                ),
              ),
              if (member.hasCoordinates && onFocusMember != null)
                DirectoryFocusMapButton(onTap: () => onFocusMember!(member)),
            ],
          ),
          if (member.bio.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(member.bio, style: const TextStyle(color: Color(0xFF334155), fontSize: 11)),
          ],
          if (hasContacts) ...[
            const SizedBox(height: 6),
            DirectoryMemberContactChips(member: member),
          ],
        ],
      ),
    );
  }
}
