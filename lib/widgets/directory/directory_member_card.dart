import 'package:flutter/material.dart';

import '../../models/directory_member.dart';
import '../../theme/app_tokens.dart';
import 'directory_avatar_badge.dart';

/// Individual community member card inside the horizontal directory strip.
class DirectoryMemberCard extends StatelessWidget {
  final DirectoryMember member;
  final bool isSelf;
  final bool isExpanded;
  final VoidCallback onTap;

  const DirectoryMemberCard({
    super.key,
    required this.member,
    required this.isSelf,
    required this.isExpanded,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Semantics(
      button: true,
      expanded: isExpanded,
      label: isSelf ? '${member.displayName} (Anda)' : member.displayName,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: AnimatedContainer(
            duration: disableAnim ? Duration.zero : const Duration(milliseconds: 150),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              color: isExpanded ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isExpanded ? const Color(0xFF0969DA) : AppTokens.controlBorder,
                width: isExpanded ? 1.5 : 1.0,
              ),
            ),
            child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  DirectoryAvatarBadge(member: member),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isSelf ? '${member.displayName} (Anda)' : member.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Color(0xFF1F2328), fontSize: 12, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          '@${member.username}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Color(0xFF64748B), fontSize: 10, fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                  ),
                  _statusPill(member.isOnline),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  _rolePill(member.role.toUpperCase()),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      member.bio.trim().isNotEmpty ? member.bio.trim() : 'Siaga komunitas',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFF475569), fontSize: 10.5),
                    ),
                  ),
                  if (member.hasCoordinates) ...[
                    const SizedBox(width: 4),
                    const Icon(Icons.my_location_rounded, size: 13, color: Color(0xFF0969DA)),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _rolePill(String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: const Color(0xFFFFFFFF),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: AppTokens.controlBorder),
    ),
    child: Text(label, style: const TextStyle(color: Color(0xFF475569), fontSize: 8.5, fontWeight: FontWeight.w800)),
  );

  Widget _statusPill(bool online) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: online ? const Color(0xFFDCFCE7) : const Color(0xFFF1F5F9),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      online ? 'Aktif' : 'Offline',
      style: TextStyle(
        color: online ? const Color(0xFF166534) : const Color(0xFF475569),
        fontSize: 9,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}
