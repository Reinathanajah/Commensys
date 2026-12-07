import 'package:flutter/material.dart';

import '../../services/calls/call_models.dart';
import '../../theme/app_tokens.dart';
import '../profile/commensys_avatar.dart';
import 'notif_stacked_emblem.dart';

/// Top slide-down banner shown when a 2nd call arrives during another active call.
/// Shows a single Commenmin logo for Admin calls, concise "Panggilan <Video/Suara> Masuk"
/// subtitle, and icon-only circular Decline (red) & Accept (green) buttons.
class IncomingCallWaitingBanner extends StatelessWidget {
  final CallSessionInfo session;
  final VoidCallback onDecline;
  final VoidCallback onAcceptAndSwitch;

  const IncomingCallWaitingBanner({
    super.key,
    required this.session,
    required this.onDecline,
    required this.onAcceptAndSwitch,
  });

  Widget _buildCircleAction({
    required Key buttonKey,
    required Color background,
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
          color: background,
          shape: const CircleBorder(),
          elevation: 3,
          shadowColor: const Color(0x55000000),
          child: InkWell(
            key: buttonKey,
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: 48,
              height: 48,
              child: Center(child: Icon(icon, color: Colors.white, size: 23)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLeadingAvatar() {
    if (session.isAdminCall) {
      return CommensysAvatar(
        key: const Key('waiting_call_commenmin_avatar'),
        avatarData: session.peerAvatarData ?? 'asset:logo_gambar',
        identityKey: session.peerUserId,
        avatarColorHex: session.peerAvatarColor,
        size: 46,
        borderWidth: 1.8,
        borderColor: Colors.white.withValues(alpha: 0.85),
      );
    }
    return NotifStackedEmblem.call(
      avatarData: session.peerAvatarData,
      identityKey: session.peerUserId,
      avatarColorHex: session.peerAvatarColor,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = session.mediaMode == CallMediaMode.video;
    final cleanName = normalizeVolunteerDisplayName(session.peerName);
    final subtitle = isVideo ? 'Panggilan Video Masuk' : 'Panggilan Suara Masuk';
    final acceptIcon = isVideo ? Icons.videocam_rounded : Icons.smartphone_rounded;

    return SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: TweenAnimationBuilder<Offset>(
              tween: Tween<Offset>(begin: const Offset(0, -1.15), end: Offset.zero),
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              builder: (context, offset, child) => FractionalTranslation(translation: offset, child: child),
              child: Material(
                key: const Key('incoming_call_waiting_banner'),
                color: const Color(0xF5040B1A),
                elevation: 14,
                shadowColor: const Color(0x88020617),
                borderRadius: BorderRadius.circular(18),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0x38FFFFFF), width: 1.1),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          _buildLeadingAvatar(),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  cleanName,
                                  key: const Key('waiting_call_caller_name'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontFamily: 'Arial',
                                    color: Colors.white,
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  subtitle,
                                  key: const Key('waiting_call_subtitle'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontFamily: 'Arial',
                                    color: AppTokens.badgeIceTint,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _buildCircleAction(
                            buttonKey: const Key('waiting_call_decline_btn'),
                            background: AppTokens.p1Fill,
                            icon: Icons.call_end_rounded,
                            tooltip: 'Tolak',
                            onTap: onDecline,
                          ),
                          const SizedBox(width: 44),
                          _buildCircleAction(
                            buttonKey: const Key('waiting_call_accept_btn'),
                            background: const Color(0xFF15803D),
                            icon: acceptIcon,
                            tooltip: 'Terima',
                            onTap: onAcceptAndSwitch,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
