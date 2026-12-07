import 'package:flutter/material.dart';

import '../../services/calls/call_models.dart';
import '../../theme/app_tokens.dart';

/// Frameless top overlay bar for active P2P & Event Group calls.
/// Places boxless Minimize + Add Participant icons together at top-right and
/// centers the 3-line frameless Group Call header without overlap across breakpoints.
class CallActiveTopBar extends StatelessWidget {
  final CallSessionInfo session;
  final bool isGroup;
  final bool isVideoCall;
  final int participantCount;
  final String statusLabel;
  final bool canAddParticipants;
  final VoidCallback onMinimize;
  final VoidCallback onAddParticipant;

  const CallActiveTopBar({
    super.key,
    required this.session,
    required this.isGroup,
    required this.isVideoCall,
    required this.participantCount,
    required this.statusLabel,
    required this.canAddParticipants,
    required this.onMinimize,
    required this.onAddParticipant,
  });

  Widget _topIconBtn({
    required Key key,
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: key,
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: Icon(
                  icon,
                  color: Colors.white,
                  size: 24,
                  shadows: const [Shadow(color: Color(0x66000000), blurRadius: 6)],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final modeTitle = '${isVideoCall ? 'Video Call' : 'Voice Call'} ($participantCount)';
    final sideReserve = canAddParticipants ? 90.0 : 48.0;

    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 6, 4),
        child: Stack(
          alignment: Alignment.topCenter,
          children: [
            if (isGroup)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: sideReserve, vertical: 2),
                child: Column(
                  key: const Key('call_group_top_header'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      modeTitle,
                      key: const Key('call_group_header_mode_count'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: 'Arial',
                        color: AppTokens.badgeIceTint,
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      session.eventTitle,
                      key: const Key('call_group_header_event_title'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: 'Arial',
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      statusLabel,
                      key: const Key('call_group_header_duration'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: 'Arial',
                        color: AppTokens.badgeIceTint,
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              )
            else
              const SizedBox(height: 44),
            Align(
              alignment: Alignment.topRight,
              child: Row(
                key: const Key('call_top_right_actions'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  _topIconBtn(
                    key: const Key('call_minimize_btn'),
                    icon: Icons.picture_in_picture_alt_rounded,
                    tooltip: 'Perkecil ke Pojok Kanan Atas',
                    onTap: onMinimize,
                  ),
                  if (canAddParticipants)
                    _topIconBtn(
                      key: const Key('call_add_participant_btn'),
                      icon: Icons.person_add_alt_1_rounded,
                      tooltip: 'Tambah Peserta',
                      onTap: onAddParticipant,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
