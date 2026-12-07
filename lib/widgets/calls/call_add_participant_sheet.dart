import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/calls/call_models.dart';
import '../../services/calls/call_signaling_controller.dart';
import '../../theme/app_tokens.dart';
import '../profile/commensys_avatar.dart';

/// Buffer page modal triggered by the "+" button during an active Event Call.
/// Loads registered non-admin event participants and lets any joined member invite them.
Future<void> showCallAddParticipantSheet(BuildContext context, CallSignalingController signaling) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Tambah Peserta Panggilan',
    builder: (_) => CallAddParticipantSheet(signaling: signaling),
  );
}

class CallAddParticipantSheet extends StatefulWidget {
  final CallSignalingController signaling;
  final VoidCallback? onClose;
  const CallAddParticipantSheet({super.key, required this.signaling, this.onClose});

  @override
  State<CallAddParticipantSheet> createState() => _CallAddParticipantSheetState();
}

class _CallAddParticipantSheetState extends State<CallAddParticipantSheet> {
  bool _loading = true;
  String? _error;
  List<EventVolunteerParticipant> _candidates = const <EventVolunteerParticipant>[];
  final Set<String> _addingIds = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_loadCandidates());
  }

  Future<void> _loadCandidates() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.signaling.fetchEventInvitees();
      if (!mounted) return;
      setState(() {
        _candidates = list;
        _loading = false;
      });
    } on Object catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat daftar peserta event. Periksa koneksi Anda.';
        _loading = false;
      });
    }
  }

  Future<void> _invite(EventVolunteerParticipant p) async {
    if (_addingIds.contains(p.userId)) return;
    setState(() => _addingIds.add(p.userId));
    try {
      await widget.signaling.addParticipantToCall(p);
    } finally {
      if (mounted) setState(() => _addingIds.remove(p.userId));
    }
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Padding(
        key: Key('call_add_participant_loading'),
        padding: EdgeInsets.symmetric(vertical: 36, horizontal: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.8, color: AppTokens.royalBlueAccent),
            ),
            SizedBox(height: 14),
            Text(
              'Memuat relawan dan peserta event...',
              textAlign: TextAlign.center,
              style: TextStyle(fontFamily: 'Arial', color: Color(0xFF061126), fontSize: 13.5, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      );
    }
    if (_error != null) {
      return Padding(
        key: const Key('call_add_participant_error'),
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFB91C1C), fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 14),
            ElevatedButton(
              key: const Key('call_add_participant_retry_btn'),
              onPressed: _loadCandidates,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTokens.royalBlueAccent,
                foregroundColor: Colors.white,
                minimumSize: const Size(120, 44),
              ),
              child: const Text('Coba Lagi'),
            ),
          ],
        ),
      );
    }
    if (_candidates.isEmpty) {
      return const Padding(
        key: Key('call_add_participant_empty'),
        padding: EdgeInsets.symmetric(vertical: 32, horizontal: 20),
        child: Text(
          'Belum ada peserta event lain yang dapat ditambahkan ke panggilan ini.',
          textAlign: TextAlign.center,
          style: TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 13.5, fontWeight: FontWeight.w600),
        ),
      );
    }
    return ListenableBuilder(
      listenable: widget.signaling,
      builder: (ctx, __) {
        final activeIds = widget.signaling.activeCallParticipantIds;
        final rosterById = {for (final m in widget.signaling.groupRoster) m.userId: m};
        const rowHeight = 62.0;
        const maxRowsHeight = (5 * rowHeight) + 4.0 + 4.0;
        return ScrollConfiguration(
          behavior: ScrollConfiguration.of(ctx).copyWith(scrollbars: false),
          child: ConstrainedBox(
            key: const Key('call_add_participant_scroll_box'),
            constraints: const BoxConstraints(maxHeight: maxRowsHeight),
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 14),
              itemCount: _candidates.length,
              separatorBuilder: (_, __) => Container(height: 1, color: const Color(0x1F0F172A)),
              itemBuilder: (_, idx) {
                final p = _candidates[idx];
                final member = rosterById[p.userId];
                final inCall = activeIds.contains(p.userId) || member != null;
                final busyAdding = _addingIds.contains(p.userId);
                final blocked = p.isCallBlockedByMe || p.isEventCallBlockedByMe;
                final canTap = !inCall && !busyAdding && !blocked;
                final roleLabel = p.role.trim().toLowerCase() == 'reporter' ? 'Pelapor' : 'Relawan';
                final actionLabel = blocked
                    ? 'Diblokir'
                    : (member?.isRinging == true
                        ? 'Dipanggil...'
                        : (member?.isBusy == true
                            ? 'Sibuk'
                            : (inCall ? 'Bergabung' : 'Tambah')));
                return SizedBox(
                  height: rowHeight,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 44,
                        height: 44,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Center(
                              child: CommensysAvatar(
                                avatarData: p.avatarData,
                                identityKey: p.userId,
                                avatarColorHex: p.avatarColor,
                                size: 42,
                                borderWidth: 1.5,
                                borderColor: AppTokens.cardBorderSoft,
                              ),
                            ),
                            if (p.isOnline)
                              Positioned(
                                right: 0,
                                bottom: 0,
                                child: Container(
                                  key: Key('call_add_online_dot_${p.userId}'),
                                  width: 12.5,
                                  height: 12.5,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF4ADE80),
                                    shape: BoxShape.circle,
                                    border: Border.all(color: Colors.white, width: 2),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              normalizeVolunteerDisplayName(p.displayName),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'Arial',
                                color: Color(0xFF061126),
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              roleLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'Arial',
                                color: Color(0xFF475569),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        key: Key('call_add_user_btn_${p.userId}'),
                        onPressed: canTap ? () => _invite(p) : null,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTokens.royalBlueAccent,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: const Color(0xFFE2E8F0),
                          disabledForegroundColor: const Color(0xFF475569),
                          minimumSize: const Size(92, 44),
                          elevation: 0,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: busyAdding
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                              )
                            : Text(actionLabel, style: const TextStyle(fontFamily: 'Arial', fontSize: 12.5, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  void _close() {
    if (widget.onClose != null) {
      widget.onClose!();
      return;
    }
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final maxModalH = math.min(540.0, math.max(240.0, MediaQuery.sizeOf(context).height - 48.0));
    final card = Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: Material(
          key: const Key('call_add_participant_sheet'),
          color: Colors.transparent,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 460, maxHeight: maxModalH),
            child: Container(
              key: const Key('call_add_participant_card'),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: const [BoxShadow(color: Color(0x66061126), blurRadius: 28, offset: Offset(0, 12))],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    color: AppTokens.navyCanvasTop,
                    padding: const EdgeInsets.fromLTRB(6, 10, 18, 10),
                    child: Row(
                      children: [
                        IconButton(
                          key: const Key('call_add_participant_close_btn'),
                          onPressed: _close,
                          tooltip: 'Tutup',
                          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                          icon: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 30),
                        ),
                        const SizedBox(width: 2),
                        const Expanded(
                          child: Text(
                            'Tambah Peserta',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Flexible(child: _buildBody(context)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (widget.onClose == null) return card;
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _close,
            child: const ColoredBox(color: Color(0x99020817)),
          ),
        ),
        card,
      ],
    );
  }
}
