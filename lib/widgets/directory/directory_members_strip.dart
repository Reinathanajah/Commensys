import 'package:flutter/material.dart';

import '../../models/directory_member.dart';
import 'directory_member_card.dart';
import 'directory_skeleton_list.dart';

class DirectoryMembersStrip extends StatelessWidget {
  final bool isLoading;
  final bool hasAnyMembers;
  final List<DirectoryMember> visible;
  final String query;
  final String? currentUserId;
  final String? expandedId;
  final ValueChanged<DirectoryMember> onMemberTap;

  const DirectoryMembersStrip({
    super.key,
    required this.isLoading,
    required this.hasAnyMembers,
    required this.visible,
    required this.query,
    required this.currentUserId,
    required this.expandedId,
    required this.onMemberTap,
  });

  @override
  Widget build(BuildContext context) {
    if (isLoading && !hasAnyMembers) return const DirectorySkeletonList();
    if (visible.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Text(
          query.isEmpty
              ? 'Belum ada pengguna komunitas terdaftar.'
              : 'Tidak ada kecocokan untuk "$query".',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xFF64748B), fontSize: 11.5),
        ),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 168),
      child: ListView.separated(
        shrinkWrap: true,
        itemCount: visible.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (_, i) {
          final member = visible[i];
          return DirectoryMemberCard(
            member: member,
            isSelf: member.isSelf || member.id == currentUserId,
            isExpanded: member.id == expandedId,
            onTap: () => onMemberTap(member),
          );
        },
      ),
    );
  }
}
