import 'package:flutter/material.dart';

import '../../../theme/app_tokens.dart';
import 'home_ticket_entry.dart';

class HomeTicketDetailActions extends StatelessWidget {
  static const int kMaxEventParticipants = 10;

  final HomeTicketEntry entry;
  final String userRole;
  final String? currentUserId;
  final bool isBusy;
  final bool hasOtherActiveAccepted;
  final Set<String> acceptedUserIds;
  final Future<void> Function(String actionType)? onDecision;
  final VoidCallback? onOpenMap;

  const HomeTicketDetailActions({
    super.key,
    required this.entry,
    required this.userRole,
    this.currentUserId,
    required this.isBusy,
    this.hasOtherActiveAccepted = false,
    this.acceptedUserIds = const <String>{},
    this.onDecision,
    this.onOpenMap,
  });

  static const Color _takeGreen = Color(0xFF15803D);

  Widget _flatActionButton({
    required Key key, required String label, required Color color,
    required String actionType, bool enabled = true,
  }) {
    final eff = enabled ? color : color.withValues(alpha: 0.38);
    return TextButton(
      key: key,
      onPressed: (!enabled || isBusy || onDecision == null) ? null : () => onDecision!(actionType),
      style: TextButton.styleFrom(
        backgroundColor: Colors.transparent, foregroundColor: eff, disabledForegroundColor: eff,
        minimumSize: const Size(64, 44), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
      child: Text(label, style: TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w700, color: eff)),
    );
  }

  Widget _legacyElevated(String label, Color bg, String actionType) => ElevatedButton(
        onPressed: isBusy ? null : () => onDecision!(actionType),
        style: ElevatedButton.styleFrom(
          backgroundColor: bg, foregroundColor: Colors.white,
          minimumSize: const Size(88, 44), elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: Text(label, style: const TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w700)),
      );

  Set<String> _collectAcceptedUserIds() {
    final inc = entry.incident;
    return <String>{
      ...inc.acceptedVolunteers.map((e) => e.trim()).where((e) => e.isNotEmpty),
      if ((inc.acceptedBy ?? '').trim().isNotEmpty) inc.acceptedBy!.trim(),
      ...acceptedUserIds.map((e) => e.trim()).where((e) => e.isNotEmpty),
    };
  }

  ({
    bool showOwnerCancel,
    bool canCancelActive,
    bool showOwnerResolve,
    bool showOtherTake,
    bool canTakeActive,
    bool isMaxParticipantsReached,
    bool canLegacyOffer,
    bool canLegacyResolve,
  }) _resolveActionState() {
    final inc = entry.incident;
    final offer = entry.offer;
    final isVolunteer = userRole == 'volunteer';
    final trimmedUid = (currentUserId ?? '').trim();
    final hasUserId = trimmedUid.isNotEmpty;
    final ref = inc.reporterRef?.trim() ?? '';
    final isOwnTicket = hasUserId ? (ref.isNotEmpty ? ref == trimmedUid : !isVolunteer) : !isVolunteer;
    final isAccepted = inc.status == 'accepted';
    final isTerminal = const {'resolved', 'cancelled', 'closed'}.contains(inc.status);
    final isOpen = const {'acknowledged', 'broadcast', 'offered'}.contains(inc.status);
    final isAcceptedByMe = (offer?.isAccepted == true) || isAccepted;
    final effAcceptedIds = _collectAcceptedUserIds();
    final isMaxReached = effAcceptedIds.length >= kMaxEventParticipants;
    final alreadyJoined = hasUserId &&
        ((offer?.isAccepted == true) || effAcceptedIds.contains(trimmedUid) || (isAccepted && effAcceptedIds.isEmpty));
    final hasDecision = onDecision != null;
    final canLegacyOffer = !hasUserId &&
        !isOwnTicket &&
        isVolunteer &&
        hasDecision &&
        (offer?.isPending == true || (!isAcceptedByMe && const {'broadcast', 'offered'}.contains(inc.status)));
    return (
      showOwnerCancel: isOwnTicket && (isOpen || isAccepted) && (hasDecision || isAccepted),
      canCancelActive: isOwnTicket && isOpen && hasDecision,
      showOwnerResolve: isOwnTicket && !isTerminal && hasDecision,
      showOtherTake: hasUserId && !isOwnTicket && (hasDecision || isAccepted || isTerminal),
      canTakeActive: hasUserId && !isOwnTicket && !isTerminal && !alreadyJoined && !isMaxReached && !hasOtherActiveAccepted && hasDecision,
      isMaxParticipantsReached: isMaxReached,
      canLegacyOffer: canLegacyOffer,
      canLegacyResolve: !hasUserId && !isOwnTicket && isVolunteer && isAcceptedByMe && hasDecision,
    );
  }

  Widget _buildOpenMapButton() => TextButton.icon(
    key: const Key('home_ticket_detail_map_btn'),
    onPressed: isBusy ? null : onOpenMap,
    icon: const Icon(Icons.map_rounded, size: 18, color: AppTokens.royalBlueAccent),
    label: const Text('Buka Peta', style: TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w700, color: AppTokens.navyCanvasTop)),
    style: TextButton.styleFrom(backgroundColor: Colors.transparent, minimumSize: const Size(44, 44), padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
  );

  List<Widget> _buildLegacyOfferButtons() => [
    OutlinedButton(
      onPressed: isBusy ? null : () => onDecision!('reject'),
      style: OutlinedButton.styleFrom(
        foregroundColor: AppTokens.p1Text,
        side: const BorderSide(color: AppTokens.p1Text, width: 1.2),
        minimumSize: const Size(76, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: const Text('Tolak', style: TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w700)),
    ),
    _legacyElevated('Terima', AppTokens.navyCanvasTop, 'accept'),
  ];

  @override
  Widget build(BuildContext context) {
    final st = _resolveActionState();
    final hasAny = st.showOwnerCancel ||
        st.showOwnerResolve ||
        st.showOtherTake ||
        st.canLegacyOffer ||
        st.canLegacyResolve ||
        onOpenMap != null;
    if (!hasAny) return const SizedBox.shrink();

    return Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        if (onOpenMap != null) _buildOpenMapButton(),
        if (st.showOwnerResolve)
          _flatActionButton(key: const Key('home_ticket_detail_resolve_btn'), label: 'Tandai Selesai', color: _takeGreen, actionType: 'resolve'),
        if (st.showOwnerCancel)
          _flatActionButton(key: const Key('home_ticket_detail_cancel_btn'), label: 'Batalkan', color: AppTokens.p1Fill, actionType: 'cancel', enabled: st.canCancelActive),
        if (st.showOtherTake && st.isMaxParticipantsReached)
          const Text(
            'Maks Partisipan suatu kejadian tercapai (10)',
            key: Key('home_ticket_detail_max_participants_warning'),
            style: TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w400, fontSize: 12.5, color: Color(0xFFDC2626)),
          ),
        if (st.showOtherTake)
          _flatActionButton(key: const Key('home_ticket_detail_take_btn'), label: 'Ambil', color: _takeGreen, actionType: 'accept', enabled: st.canTakeActive),
        if (st.canLegacyOffer) ..._buildLegacyOfferButtons(),
        if (st.canLegacyResolve) _legacyElevated('Selesai', _takeGreen, 'resolve'),
      ],
    );
  }
}
