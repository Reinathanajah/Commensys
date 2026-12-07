import 'package:flutter/material.dart';

import '../../services/calls/call_models.dart';
import '../../services/calls/call_rtc_engine.dart';
import '../../theme/app_tokens.dart';
import '../profile/commensys_avatar.dart';

/// Individual participant tile inside the Zoom-style 4-per-frame CallGroupStage.
class CallGroupTile extends StatelessWidget {
  final CallGroupMember member;
  final CallMediaMode mediaMode;
  final CallRtcEngine rtc;
  final double tileWidth;
  final bool isLocalCamEnabled;
  final bool isLocalMuted;
  final VoidCallback? onFlipCamera;
  final int flipCount;

  const CallGroupTile({
    super.key,
    required this.member,
    required this.mediaMode,
    required this.rtc,
    required this.tileWidth,
    required this.isLocalCamEnabled,
    required this.isLocalMuted,
    this.onFlipCamera,
    this.flipCount = 0,
  });

  String _statusText() {
    if (member.isBusy) return 'Dalam panggilan lain...';
    if (member.isRinging) return 'Memanggil...';
    if (member.isSelf) return isLocalMuted ? 'Anda (Dibisukan)' : 'Anda';
    return 'Terhubung';
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = mediaMode == CallMediaMode.video;
    final hasLiveVideo = isVideo &&
        (member.isSelf ? isLocalCamEnabled : (member.isActive && rtc.isParticipantVideoEnabled(member.userId)));
    final avatarSize = (tileWidth * 0.28).clamp(48.0, 84.0);
    final cleanName = normalizeVolunteerDisplayName(member.displayName);
    final status = _statusText();
    final statusColor = member.isBusy ? const Color(0xFFFDE68A) : AppTokens.badgeIceTint;

    return Container(
      key: Key('call_group_tile_${member.userId}'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF0C1F42),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: member.isActive ? const Color(0x5593C5FD) : const Color(0x44CBD5E1),
          width: 1.4,
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (hasLiveVideo)
            Positioned.fill(
              child: member.isSelf
                  ? rtc.buildLocalVideoView(key: const Key('call_group_local_video'))
                  : rtc.buildParticipantVideoView(member.userId, key: Key('call_group_remote_video_${member.userId}')),
            )
          else
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CommensysAvatar(
                      avatarData: member.avatarData,
                      identityKey: member.userId,
                      avatarColorHex: member.avatarColor,
                      size: avatarSize,
                      borderWidth: 2,
                      borderColor: Colors.white,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      cleanName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: 'Arial',
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: 'Arial',
                        color: statusColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (hasLiveVideo)
            Positioned(
              left: 10,
              right: (member.isSelf && onFlipCamera != null) ? 54 : 10,
              bottom: 10,
              child: Align(
                alignment: Alignment.bottomLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xC8061126),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    member.isSelf ? '$cleanName (Anda)' : cleanName,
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
              ),
            ),
          if (hasLiveVideo && member.isSelf && onFlipCamera != null)
            Positioned(
              right: 4,
              bottom: 4,
              child: Tooltip(
                message: 'Balik Kamera',
                child: Semantics(
                  button: true,
                  label: 'Balik Kamera',
                  child: GestureDetector(
                    key: const Key('call_group_local_flip_btn'),
                    behavior: HitTestBehavior.opaque,
                    onTap: onFlipCamera,
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: const BoxDecoration(
                            color: Color(0xA607142E),
                            shape: BoxShape.circle,
                          ),
                          child: AnimatedRotation(
                            key: const Key('call_group_local_flip_rotation'),
                            turns: flipCount.toDouble(),
                            duration: const Duration(milliseconds: 480),
                            curve: Curves.easeInOutCubic,
                            child: const Icon(Icons.sync_rounded, color: Colors.white, size: 21),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
