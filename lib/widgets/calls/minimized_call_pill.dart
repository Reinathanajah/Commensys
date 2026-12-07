import 'package:flutter/material.dart';

import '../../services/calls/call_active_session_controller.dart';
import '../../services/calls/call_models.dart';
import '../../services/calls/call_signaling_controller.dart';
import '../../theme/app_tokens.dart';
import '../profile/commensys_avatar.dart';

/// Top-right in-app minimized call PiP surface for both Voice Call and Video Call.
/// Uses darker deep-navy (#040B1A) so it never blends into the app canvas, generous height
/// so circular buttons never feel cramped, boxless top-right expand icon, 2 footer buttons
/// for Voice Call (Mic, Hangup) and 3 footer buttons for Video Call (Mic, Camera, Hangup).
class MinimizedCallPill extends StatefulWidget {
  final CallSignalingController signaling;
  const MinimizedCallPill({super.key, required this.signaling});

  @override
  State<MinimizedCallPill> createState() => _MinimizedCallPillState();
}

class _MinimizedCallPillState extends State<MinimizedCallPill> {
  late final CallActiveSessionController _activeCtrl = CallActiveSessionController(widget.signaling);

  @override
  void dispose() {
    _activeCtrl.dispose();
    super.dispose();
  }

  Widget _miniAction({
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
        child: InkWell(
          key: key,
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                child: Icon(icon, color: fg, size: 19),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _expandCornerBtn() {
    return Tooltip(
      message: 'Perbesar Panggilan',
      child: Semantics(
        button: true,
        label: 'Perbesar Panggilan',
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: const Key('minimized_call_expand_btn'),
            onTap: widget.signaling.expandCall,
            customBorder: const CircleBorder(),
            child: const SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: Icon(
                  Icons.open_in_full_rounded,
                  color: Colors.white,
                  size: 19,
                  shadows: [Shadow(color: Color(0x88000000), blurRadius: 6)],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVideoCard(CallSessionInfo s, double screenW, bool isConnected, bool isGroup) {
    final pipW = screenW >= 600 ? 186.0 : 168.0;
    final pipH = screenW >= 600 ? 236.0 : 214.0;
    final showRemote = isConnected && _activeCtrl.isRemoteCamEnabled;
    final camOn = _activeCtrl.isCamEnabled;
    final peerLabel = normalizeVolunteerDisplayName(s.peerName);

    return Material(
      key: const Key('minimized_call_floating_box'),
      color: Colors.transparent,
      child: Container(
        width: pipW,
        height: pipH,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xFF040B1A),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xCCFFFFFF), width: 1.5),
          boxShadow: const [BoxShadow(color: Color(0x88020617), blurRadius: 20, offset: Offset(0, 8))],
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              button: true,
              label: 'Perbesar Video Panggilan',
              child: GestureDetector(
                key: const Key('minimized_call_expand_tap'),
                behavior: HitTestBehavior.opaque,
                onTap: widget.signaling.expandCall,
                child: showRemote
                    ? widget.signaling.rtc.buildRemoteVideoView(key: const Key('minimized_remote_video'))
                    : Padding(
                        padding: const EdgeInsets.only(top: 12, bottom: 52),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CommensysAvatar(
                                avatarData: s.peerAvatarData,
                                identityKey: s.peerUserId,
                                avatarColorHex: s.peerAvatarColor,
                                size: 56,
                                borderWidth: 2,
                                borderColor: Colors.white,
                              ),
                              if (!isGroup) ...[
                                const SizedBox(height: 8),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 10),
                                  child: Text(
                                    peerLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontFamily: 'Arial',
                                      color: Colors.white,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
              ),
            ),
            Positioned(top: 0, right: 0, child: _expandCornerBtn()),
            Positioned(
              left: 6,
              right: 6,
              bottom: 12,
              child: Row(
                key: const Key('minimized_video_footer_controls'),
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _miniAction(
                    key: const Key('minimized_call_mute_btn'),
                    icon: _activeCtrl.isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
                    tooltip: _activeCtrl.isMuted ? 'Aktifkan Mikrofon' : 'Bisukan Mikrofon',
                    bg: _activeCtrl.isMuted ? AppTokens.royalBlueAccent : Colors.white,
                    fg: _activeCtrl.isMuted ? Colors.white : AppTokens.navyCanvasTop,
                    onTap: _activeCtrl.toggleMute,
                  ),
                  _miniAction(
                    key: const Key('minimized_call_cam_btn'),
                    icon: camOn ? Icons.videocam_rounded : Icons.videocam_off_rounded,
                    tooltip: camOn ? 'Matikan Kamera' : 'Nyalakan Kamera',
                    bg: camOn ? AppTokens.royalBlueAccent : Colors.white,
                    fg: camOn ? Colors.white : AppTokens.navyCanvasTop,
                    onTap: _activeCtrl.toggleCamera,
                  ),
                  _miniAction(
                    key: const Key('minimized_call_hangup_btn'),
                    icon: Icons.call_end_rounded,
                    tooltip: 'Akhiri Panggilan',
                    bg: AppTokens.p1Fill,
                    fg: Colors.white,
                    onTap: widget.signaling.endOrRejectCall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVoiceCard(CallSessionInfo s, double screenW, String status, bool isGroup) {
    final cardW = screenW >= 600 ? 186.0 : 168.0;
    final cardH = screenW >= 600 ? 204.0 : 190.0;
    final label = isGroup ? s.eventTitle : normalizeVolunteerDisplayName(s.peerName);

    return Material(
      key: const Key('minimized_call_floating_box'),
      color: Colors.transparent,
      child: Container(
        width: cardW,
        height: cardH,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xFF040B1A),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xCCFFFFFF), width: 1.5),
          boxShadow: const [BoxShadow(color: Color(0x88020617), blurRadius: 20, offset: Offset(0, 8))],
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              button: true,
              label: 'Perbesar Panggilan',
              child: GestureDetector(
                key: const Key('minimized_call_expand_tap'),
                behavior: HitTestBehavior.opaque,
                onTap: widget.signaling.expandCall,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 18, 12, 58),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CommensysAvatar(
                          avatarData: s.peerAvatarData,
                          identityKey: s.peerUserId,
                          avatarColorHex: s.peerAvatarColor,
                          size: 48,
                          borderWidth: 1.8,
                          borderColor: Colors.white,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontFamily: 'Arial',
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          status,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontFamily: 'Arial',
                            color: AppTokens.badgeIceTint,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(top: 0, right: 0, child: _expandCornerBtn()),
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Row(
                key: const Key('minimized_voice_footer_controls'),
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _miniAction(
                    key: const Key('minimized_call_mute_btn'),
                    icon: _activeCtrl.isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
                    tooltip: _activeCtrl.isMuted ? 'Aktifkan Mikrofon' : 'Bisukan Mikrofon',
                    bg: _activeCtrl.isMuted ? AppTokens.royalBlueAccent : Colors.white,
                    fg: _activeCtrl.isMuted ? Colors.white : AppTokens.navyCanvasTop,
                    onTap: _activeCtrl.toggleMute,
                  ),
                  _miniAction(
                    key: const Key('minimized_call_hangup_btn'),
                    icon: Icons.call_end_rounded,
                    tooltip: 'Akhiri Panggilan',
                    bg: AppTokens.p1Fill,
                    fg: Colors.white,
                    onTap: widget.signaling.endOrRejectCall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.sizeOf(context).width;
    return ListenableBuilder(
      listenable: Listenable.merge([widget.signaling, _activeCtrl]),
      builder: (context, _) {
        final s = widget.signaling.activeCall;
        if (s == null) return const SizedBox.shrink();
        final isVideo = s.mediaMode == CallMediaMode.video;
        final isConnected = widget.signaling.phase == CallPhase.active;
        final isGroup = widget.signaling.isGroupCallView;
        final status = isConnected ? _activeCtrl.formattedDuration : 'Memanggil...';
        return isVideo
            ? _buildVideoCard(s, screenW, isConnected, isGroup)
            : _buildVoiceCard(s, screenW, status, isGroup);
      },
    );
  }
}
