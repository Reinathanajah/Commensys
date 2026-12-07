import '../../models/directory_member.dart';

/// Filters directory members by online status and free-text query.
List<DirectoryMember> filterDirectoryMembers(
  List<DirectoryMember> members, {
  required String query,
  required bool onlineOnly,
}) {
  final q = query.trim().toLowerCase();
  return members.where((m) {
    if (onlineOnly && !m.isOnline) return false;
    if (q.isEmpty) return true;
    return m.displayName.toLowerCase().contains(q) ||
        m.username.toLowerCase().contains(q) ||
        m.role.toLowerCase().contains(q) ||
        m.bio.toLowerCase().contains(q) ||
        m.instagram.toLowerCase().contains(q);
  }).toList();
}
