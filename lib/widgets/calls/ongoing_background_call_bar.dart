import 'package:flutter/material.dart';

import '../../services/calls/call_active_session_controller.dart';
import '../../services/calls/call_models.dart';
import '../../services/calls/call_signaling_controller.dart';
import '../../theme/app_tokens.dart';
import '../profile/commensys_avatar.dart';

/// Outside-the-app / Homescreen horizontal rectangular ongoing call bar.
/// Responsive across mobile portrait & landscape: darker deep-navy surface so it never
/// blends into backgrounds, generous vertical height around circular buttons, center-justified
/// caller name without middots, 2 buttons for Voice Call & 3 buttons for Video Call.
class OngoingBackgroundCallBar extends StatefulWidget {
  final CallSignalingController signaling;
  final VoidCallback? onReturnToCall;

  const OngoingBackgroundCallBar({
    super.key,
    required this.signaling,
    this.onReturnToCall,
  });

  @override
  State<OngoingBackgroundCallBar> createState() => _OngoingBackgroundCallBarState();
}

class _OngoingBackgroundCallBarState extends State<OngoingBackgroundCallBar> {
  late final CallActiveSessionController _activeCtrl = CallActiveSessionController(widget.signaling);

  @override
  void dispose() {
    _activeCtrl.dispose();
    super.dispose();
  }

  void _handleReturn() {
    widget.signaling.expandCall();
    widget.onReturnToCall?.call();
  }

  Widget _circleBtn({
    required Key key,
    required IconData icon,
    required String tooltip,
    required Color bg,
    required Color fg,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: Material(
          color: bg,
          shape: const CircleBorder(),
          elevation: 2,
          shadowColor: const Color(0x55000000),
          child: InkWell(
            key: key,
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(child: Icon(icon, color: fg, size: 20)),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildActionButtons(bool isVideo) {
    final camOn = _activeCtrl.isCamEnabled;
    final gap = isVideo ? 8.0 : 10.0;
    return [
      _circleBtn(
        key: const Key('bg_call_bar_mute_btn'),
        icon: _activeCtrl.isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
        tooltip: _activeCtrl.isMuted ? 'Aktifkan Mikrofon' : 'Bisukan Mikrofon',
        bg: _activeCtrl.isMuted ? AppTokens.royalBlueAccent : Colors.white,
        fg: _activeCtrl.isMuted ? Colors.white : AppTokens.navyCanvasTop,
        onTap: _activeCtrl.toggleMute,
      ),
      if (isVideo) ...[
        SizedBox(width: gap),
        _circleBtn(
          key: const Key('bg_call_bar_cam_btn'),
          icon: camOn ? Icons.videocam_rounded : Icons.videocam_off_rounded,
          tooltip: camOn ? 'Matikan Kamera' : 'Nyalakan Kamera',
          bg: camOn ? AppTokens.royalBlueAccent : Colors.white,
          fg: camOn ? Colors.white : AppTokens.navyCanvasTop,
          onTap: _activeCtrl.toggleCamera,
        ),
      ],
      SizedBox(width: gap),
      _circleBtn(
        key: const Key('bg_call_bar_hangup_btn'),
        icon: Icons.call_end_rounded,
        tooltip: 'Akhiri Panggilan',
        bg: AppTokens.p1Fill,
        fg: Colors.white,
        onTap: widget.signaling.endOrRejectCall,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;

    return ListenableBuilder(
      listenable: Listenable.merge([widget.signaling, _activeCtrl]),
      builder: (context, _) {
        final s = widget.signaling.activeCall;
        if (s == null) return const SizedBox.shrink();
        final isVideo = s.mediaMode == CallMediaMode.video;
        final isConnected = widget.signaling.phase == CallPhase.active;
        final isGroup = widget.signaling.isGroupCallView;
        final title = isGroup ? s.eventTitle : normalizeVolunteerDisplayName(s.peerName);
        final status = isConnected ? _activeCtrl.formattedDuration : 'Memanggil...';

        return SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: isLandscape ? 760 : 540),
              child: Padding(
                padding: EdgeInsets.fromLTRB(isLandscape ? 20 : 12, 10, isLandscape ? 20 : 12, 0),
                child: Material(
                  key: const Key('ongoing_background_call_bar'),
                  color: const Color(0xFF040B1A),
                  elevation: 14,
                  shadowColor: const Color(0x99020617),
                  borderRadius: BorderRadius.circular(18),
                  child: Container(
                    key: const Key('ongoing_background_call_bar_box'),
                    constraints: const BoxConstraints(minHeight: 82),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
                    decoration: BoxDecoration(
                      color: const Color(0xFF040B1A),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0x38FFFFFF), width: 1.2),
                    ),
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final actionsW = isVideo ? 152.0 : 102.0;
                        final canTrueCenter = box.maxWidth >= (actionsW * 2) + 110.0;
                        final leftInset = canTrueCenter ? actionsW + 6.0 : 54.0;
                        final rightInset = actionsW + 8.0;

                        return Stack(
                          alignment: Alignment.center,
                          children: [
                            Positioned.fill(
                              child: Semantics(
                                button: true,
                                label: 'Kembali ke Panggilan',
                                child: GestureDetector(
                                  key: const Key('bg_call_bar_return_tap'),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: _handleReturn,
                                  child: const SizedBox.expand(),
                                ),
                              ),
                            ),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: IgnorePointer(
                                child: CommensysAvatar(
                                  avatarData: s.peerAvatarData,
                                  identityKey: s.peerUserId,
                                  avatarColorHex: s.peerAvatarColor,
                                  size: 44,
                                  borderWidth: 1.6,
                                  borderColor: Colors.white,
                                ),
                              ),
                            ),
                            Padding(
                              padding: EdgeInsets.only(left: leftInset, right: rightInset),
                              child: IgnorePointer(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Text(
                                      title,
                                      key: const Key('bg_call_bar_title'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontFamily: 'Arial',
                                        color: Colors.white,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      status,
                                      key: const Key('bg_call_bar_duration'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontFamily: 'Arial',
                                        color: AppTokens.badgeIceTint,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        fontFeatures: [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: Row(
                                key: const Key('bg_call_bar_actions'),
                                mainAxisSize: MainAxisSize.min,
                                children: _buildActionButtons(isVideo),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
