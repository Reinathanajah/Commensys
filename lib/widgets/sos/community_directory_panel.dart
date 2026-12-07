import 'package:flutter/material.dart';

import '../../models/directory_member.dart';
import '../directory/directory_filter.dart';
import '../directory/directory_header.dart';
import '../directory/directory_member_detail_card.dart';
import '../directory/directory_members_strip.dart';
import '../directory/directory_search_bar.dart';

/// Commensys Community Directory ("Komunitas Siaga") panel.
class CommunityDirectoryPanel extends StatefulWidget {
  final List<DirectoryMember> members;
  final bool isLoading;
  final String? errorMessage;
  final String? currentUserId;
  final VoidCallback? onRefresh;
  final ValueChanged<DirectoryMember>? onFocusMember;
  final VoidCallback? onSwitchToForm;

  const CommunityDirectoryPanel({
    super.key,
    required this.members,
    this.isLoading = false,
    this.errorMessage,
    this.currentUserId,
    this.onRefresh,
    this.onFocusMember,
    this.onSwitchToForm,
  });

  @override
  State<CommunityDirectoryPanel> createState() => _CommunityDirectoryPanelState();
}

class _CommunityDirectoryPanelState extends State<CommunityDirectoryPanel> {
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  String _query = '';
  bool _onlineOnly = false;
  String? _expandedId;

  @override
  void initState() {
    super.initState();
    _searchFocus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = filterDirectoryMembers(widget.members, query: _query, onlineOnly: _onlineOnly);
    final expandedMember = visible.where((m) => m.id == _expandedId).firstOrNull;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFD0D7DE), width: 1.5),
        boxShadow: const [BoxShadow(color: Color(0x1F0F172A), blurRadius: 10, offset: Offset(0, 4))],
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DirectoryHeader(
              onlineCount: widget.members.where((m) => m.isOnline).length,
              totalCount: widget.members.length,
              isLoading: widget.isLoading,
              onlineOnly: _onlineOnly,
              onToggleOnlineOnly: () => setState(() => _onlineOnly = !_onlineOnly),
              onRefresh: widget.onRefresh,
              onSwitchToForm: widget.onSwitchToForm,
            ),
            const SizedBox(height: 8),
            DirectorySearchBar(
              controller: _searchCtrl,
              focusNode: _searchFocus,
              query: _query,
              onChanged: (val) => setState(() => _query = val),
              onClear: () {
                _searchCtrl.clear();
                setState(() => _query = '');
              },
            ),
            const SizedBox(height: 10),
            if (widget.errorMessage != null)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: Text(widget.errorMessage!, style: const TextStyle(color: Color(0xFFB42318), fontSize: 11)),
              ),
            DirectoryMembersStrip(
              isLoading: widget.isLoading,
              hasAnyMembers: widget.members.isNotEmpty,
              visible: visible,
              query: _query,
              currentUserId: widget.currentUserId,
              expandedId: _expandedId,
              onMemberTap: (m) {
                setState(() => _expandedId = m.id == _expandedId ? null : m.id);
                if (m.hasCoordinates) widget.onFocusMember?.call(m);
              },
            ),
            if (expandedMember != null) ...[
              const SizedBox(height: 8),
              DirectoryMemberDetailCard(member: expandedMember, onFocusMember: widget.onFocusMember),
            ],
          ],
        ),
      ),
    );
  }
}
