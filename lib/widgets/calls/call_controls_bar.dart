import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Frameless icon-only call controls separated cleanly between Voice Call and Video Call.
class CallControlsBar extends StatelessWidget {
  final bool isVideoCall, canUpgradeToVideo, isMuted, isCamEnabled, isSpeakerOn;
  final VoidCallback onToggleMute, onToggleCamera, onToggleSpeaker, onEndCall;
  final VoidCallback? onUpgradeToVideo;

  const CallControlsBar({
    super.key,
    this.isVideoCall = false,
    this.canUpgradeToVideo = false,
    required this.isMuted,
    required this.isCamEnabled,
    required this.isSpeakerOn,
    required this.onToggleMute,
    required this.onToggleCamera,
    required this.onToggleSpeaker,
    required this.onEndCall,
    this.onUpgradeToVideo,
  });

  Widget _roundBtn({
    required Key key,
    required Widget iconWidget,
    required String tooltip,
    required bool active,
    required VoidCallback? onTap,
    Color? overrideBg,
    double size = 54,
  }) {
    final disabled = onTap == null;
    final bg = overrideBg ?? (active ? AppTokens.royalBlueAccent : Colors.white);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: !disabled,
        label: tooltip,
        child: Opacity(
          opacity: disabled ? 0.45 : 1.0,
          child: Material(
            color: bg,
            shape: const CircleBorder(),
            elevation: active ? 4 : 2,
            shadowColor: const Color(0x440A1938),
            child: InkWell(
              key: key,
              onTap: onTap,
              customBorder: const CircleBorder(),
              child: SizedBox(
                width: size,
                height: size,
                child: Center(child: iconWidget),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildVideoButtons(double btnSize, double iconSize) {
    if (!isVideoCall) {
      if (!canUpgradeToVideo || onUpgradeToVideo == null) return const [];
      return [
        _roundBtn(
          key: const Key('call_ctrl_upgrade_video_btn'),
          iconWidget: Icon(Icons.videocam_rounded, color: AppTokens.navyCanvasTop, size: iconSize),
          tooltip: 'Beralih ke Panggilan Video',
          active: false,
          size: btnSize,
          onTap: onUpgradeToVideo,
        ),
      ];
    }
    return [
      _roundBtn(
        key: const Key('call_ctrl_cam_btn'),
        iconWidget: Icon(
          isCamEnabled ? Icons.videocam_rounded : Icons.videocam_off_rounded,
          color: isCamEnabled ? Colors.white : AppTokens.navyCanvasTop,
          size: iconSize,
        ),
        tooltip: isCamEnabled ? 'Matikan Kamera' : 'Nyalakan Kamera',
        active: isCamEnabled,
        size: btnSize,
        onTap: onToggleCamera,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 390;
    final btnSize = isVideoCall && compact ? 50.0 : 54.0;
    final hangupSize = isVideoCall && compact ? 54.0 : 58.0;
    final iconSize = btnSize >= 52 ? 23.0 : 21.0;

    return Wrap(
      key: const Key('call_controls_bar'),
      spacing: compact ? 14 : 20,
      runSpacing: 12,
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _roundBtn(
          key: const Key('call_ctrl_mute_btn'),
          iconWidget: Icon(
            isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
            color: isMuted ? Colors.white : AppTokens.navyCanvasTop,
            size: iconSize,
          ),
          tooltip: isMuted ? 'Aktifkan Mikrofon' : 'Bisukan Mikrofon',
          active: isMuted,
          size: btnSize,
          onTap: onToggleMute,
        ),
        ..._buildVideoButtons(btnSize, iconSize),
        _roundBtn(
          key: const Key('call_ctrl_speaker_btn'),
          iconWidget: Icon(
            isSpeakerOn ? Icons.volume_up_rounded : Icons.hearing_rounded,
            color: isSpeakerOn ? Colors.white : AppTokens.navyCanvasTop,
            size: iconSize,
          ),
          tooltip: isSpeakerOn ? 'Matikan Speaker' : 'Aktifkan Speaker',
          active: isSpeakerOn,
          size: btnSize,
          onTap: onToggleSpeaker,
        ),
        _roundBtn(
          key: const Key('call_ctrl_hangup_btn'),
          iconWidget: const Icon(Icons.call_end_rounded, color: Colors.white, size: 26),
          tooltip: 'Akhiri Panggilan',
          active: true,
          overrideBg: AppTokens.p1Fill,
          size: hangupSize,
          onTap: onEndCall,
        ),
      ],
    );
  }
}
