import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session_service.dart';
import '../../services/relations/user_relations_controller.dart';
import '../../theme/app_tokens.dart';
import '../profile/profile_motion.dart';
import '../sos/home/ticket_pile/ticket_reporter_profile_data.dart';
import '../sos/home/ticket_pile/ticket_reporter_profile_view.dart';

/// Opens a full encountered-user profile modal from Search Users.
/// Strictly omits every call control and exposes synced Hide Event + Block Call toggles.
Future<void> showSearchUserProfileModal(
  BuildContext context, {
  required TicketReporterProfileData initialProfile,
  required ApiClient api,
  required AuthSessionService? authSession,
  required UserRelationsController? relations,
}) => showProfileGenieDialog<void>(
  context,
  barrierLabel: 'Profil Pengguna',
  beginScale: 0.92,
  builder: (_) => SearchUserProfileModal(
    initialProfile: initialProfile,
    api: api,
    authSession: authSession,
    relations: relations,
  ),
);

class SearchUserProfileModal extends StatefulWidget {
  final TicketReporterProfileData initialProfile;
  final ApiClient api;
  final AuthSessionService? authSession;
  final UserRelationsController? relations;

  const SearchUserProfileModal({
    super.key,
    required this.initialProfile,
    required this.api,
    required this.authSession,
    required this.relations,
  });

  @override
  State<SearchUserProfileModal> createState() => _SearchUserProfileModalState();
}

class _SearchUserProfileModalState extends State<SearchUserProfileModal> {
  late TicketReporterProfileData _profile;
  bool _savingMute = false, _savingBlock = false;

  String get _auth => (widget.authSession?.currentSession?.authorizationHeader ?? '').trim();

  @override
  void initState() {
    super.initState();
    _profile = widget.relations == null
        ? widget.initialProfile
        : applyRelationSnapshot(widget.initialProfile, widget.relations!);
    widget.relations?.addListener(_onRelationsChanged);
  }

  @override
  void dispose() {
    widget.relations?.removeListener(_onRelationsChanged);
    super.dispose();
  }

  void _onRelationsChanged() {
    final rel = widget.relations;
    if (!mounted || rel == null) return;
    setState(() => _profile = applyRelationSnapshot(_profile, rel));
  }

  Future<void> _toggle({required bool isMute, required bool next}) async {
    final targetId = (_profile.userId ?? '').trim();
    if (targetId.isEmpty || _profile.isSelf) return;
    setState(() {
      if (isMute) {
        _savingMute = true;
        _profile = _profile.copyWith(isMutedByMe: next);
      } else {
        _savingBlock = true;
        _profile = _profile.copyWith(isCallBlockedByMe: next);
      }
    });
    final ok = await executeReporterRelationToggle(
      targetId: targetId,
      isMute: isMute,
      next: next,
      relations: widget.relations,
      api: widget.api,
      authHeader: _auth,
    );
    if (!mounted) return;
    setState(() {
      if (isMute) {
        _savingMute = false;
        if (!ok) _profile = _profile.copyWith(isMutedByMe: !next);
      } else {
        _savingBlock = false;
        if (!ok) _profile = _profile.copyWith(isCallBlockedByMe: !next);
      }
    });
    if (!ok) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Gagal memperbarui pengaturan blokir pengguna.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxH = ((MediaQuery.maybeSizeOf(context)?.height ?? 800) * 0.88).clamp(280.0, 720.0);
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      elevation: 0,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 440, maxHeight: maxH),
        child: Container(
          key: const Key('search_user_profile_modal'),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: AppTokens.cardBorderSoft, width: 1.4),
            boxShadow: const [BoxShadow(color: AppTokens.navyCanvasTop, offset: Offset(0, 4))],
          ),
          child: TicketReporterProfileView(
            key: const ValueKey<String>('search_user_profile_view'),
            profile: _profile,
            canManageRelations: _auth.isNotEmpty,
            showRelationToggles: true,
            showHideEventToggle: true,
            showEventCallBlockToggle: false,
            hideEventLabel: 'Hide Event',
            blockAllLabel: 'Block Call',
            showCallControls: false,
            isSavingMute: _savingMute,
            isSavingBlock: _savingBlock,
            backIcon: Icons.close_rounded,
            backTooltip: 'Tutup',
            onMuteChanged: (v) => _toggle(isMute: true, next: v),
            onBlockCallChanged: (v) => _toggle(isMute: false, next: v),
            onBack: () => Navigator.of(context).maybePop(),
          ),
        ),
      ),
    );
  }
}
