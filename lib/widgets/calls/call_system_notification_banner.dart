import 'dart:ui';

import 'package:flutter/material.dart';

import '../../services/calls/call_models.dart';
import '../../theme/app_tokens.dart';
import 'notif_stacked_emblem.dart';

/// Borderless semi-transparent incoming call OS notification card with periodic avatar nudge.
class CallSystemNotificationBanner extends StatefulWidget {
  final CallSessionInfo session;
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  final VoidCallback? onTapBody;
  final bool animateInTests;

  const CallSystemNotificationBanner({
    super.key,
    required this.session,
    required this.onAccept,
    required this.onDecline,
    this.onTapBody,
    this.animateInTests = false,
  });

  @override
  State<CallSystemNotificationBanner> createState() => _CallSystemNotificationBannerState();
}

class _CallSystemNotificationBannerState extends State<CallSystemNotificationBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _nudgeCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1650),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final isTest = WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');
    if (disableAnim || (isTest && !widget.animateInTests)) {
      if (_nudgeCtrl.isAnimating) _nudgeCtrl.stop();
    } else if (!_nudgeCtrl.isAnimating) {
      _nudgeCtrl.repeat();
    }
  }

  @override
  void dispose() {
    _nudgeCtrl.dispose();
    super.dispose();
  }

  /// Periodic subtle upward pop ("mencuat dikit ke atas") signaling live ringing without a pill badge.
  double _computeNudgeDy(double t) {
    if (t < 0.08) return 0.0;
    if (t < 0.16) return -4.5 * Curves.easeOut.transform((t - 0.08) / 0.08);
    if (t < 0.24) return -4.5 * (1.0 - Curves.easeIn.transform((t - 0.16) / 0.08));
    if (t < 0.30) return -2.6 * Curves.easeOut.transform((t - 0.24) / 0.06);
    if (t < 0.36) return -2.6 * (1.0 - Curves.easeIn.transform((t - 0.30) / 0.06));
    return 0.0;
  }

  Widget _buildRectAction({
    required Key buttonKey,
    required Color color,
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
  }) {
    return Expanded(
      child: SizedBox(
        height: 36,
        child: Material(
          color: color,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            key: buttonKey,
            onTap: onPressed,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: Colors.white, size: 15),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Arial',
                        color: Colors.white,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final isVideo = s.mediaMode == CallMediaMode.video;
    final cleanName = normalizeVolunteerDisplayName(s.peerName);
    final modeLabel = isVideo ? 'Video Call' : 'Voice Call';
    final modeIcon = isVideo ? Icons.videocam_rounded : Icons.call_rounded;

    return Material(
      key: const Key('call_os_notification_banner'),
      color: Colors.transparent,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: InkWell(
            onTap: widget.onTapBody,
            borderRadius: BorderRadius.circular(18),
            child: Container(
              key: const Key('call_os_notif_surface'),
              padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
              decoration: BoxDecoration(
                color: const Color(0xB80B162C),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      AnimatedBuilder(
                        animation: _nudgeCtrl,
                        builder: (_, child) => Transform.translate(
                          key: const Key('call_os_notif_ring_nudge'),
                          offset: Offset(0, _computeNudgeDy(_nudgeCtrl.value)),
                          child: child,
                        ),
                        child: NotifStackedEmblem.call(
                          avatarData: s.peerAvatarData,
                          identityKey: s.peerUserId,
                          avatarColorHex: s.peerAvatarColor,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    cleanName,
                                    key: const Key('call_os_notif_caller_name'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: 'Arial',
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      height: 1.18,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Icon(
                                  modeIcon,
                                  key: const Key('call_os_notif_mode_icon'),
                                  color: Colors.white,
                                  size: 15,
                                ),
                              ],
                            ),
                            const SizedBox(height: 1.5),
                            Text(
                              modeLabel,
                              key: const Key('call_os_notif_mode_label'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'Arial',
                                color: Color(0xFFA8B5C8),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w400,
                                height: 1.2,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              s.eventTitle,
                              key: const Key('call_os_notif_event_title'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'Arial',
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                height: 1.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _buildRectAction(
                        buttonKey: const Key('call_os_notif_decline_btn'),
                        color: AppTokens.p1Fill,
                        icon: Icons.call_end_rounded,
                        label: 'Tolak',
                        onPressed: widget.onDecline,
                      ),
                      const SizedBox(width: 8),
                      _buildRectAction(
                        buttonKey: const Key('call_os_notif_accept_btn'),
                        color: AppTokens.royalBlueAccent,
                        icon: modeIcon,
                        label: 'Terima',
                        onPressed: widget.onAccept,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
