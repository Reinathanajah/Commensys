import 'package:flutter/material.dart';

import '../../services/notifications/widget_notification_models.dart';
import '../../theme/app_tokens.dart';
import '../profile/commensys_avatar.dart';

/// Tilted Commensys shield + sender avatar emblem shared by Call and Envelope OS notifications.
class NotifStackedEmblem extends StatelessWidget {
  final bool wrapShieldInDarkCircle;
  final bool showSenderAvatar;
  final String? avatarData;
  final String? identityKey;
  final String? avatarColorHex;
  final double shieldSize;
  final double avatarSize;
  final Key? shieldKey;
  final Key? avatarKey;

  const NotifStackedEmblem.call({
    super.key,
    required this.avatarData,
    required this.identityKey,
    this.avatarColorHex,
    this.shieldSize = 40,
    this.avatarSize = 42,
    this.shieldKey = const Key('call_os_notif_shield_circle'),
    this.avatarKey = const Key('call_os_notif_caller_avatar'),
  })  : wrapShieldInDarkCircle = true,
        showSenderAvatar = true;

  const NotifStackedEmblem.envelope({
    super.key,
    required bool isSystemSender,
    this.avatarData,
    this.identityKey,
    this.avatarColorHex,
    this.shieldSize = 24,
    this.avatarSize = 24,
    this.shieldKey = const Key('envelope_os_notif_shield_logo'),
    this.avatarKey = const Key('envelope_os_notif_sender_avatar'),
  })  : wrapShieldInDarkCircle = false,
        showSenderAvatar = !isSystemSender;

  Widget _buildShieldMark() {
    final image = Image.asset(
      kCommensysSystemAvatarAsset,
      width: wrapShieldInDarkCircle ? shieldSize * 0.64 : shieldSize,
      height: wrapShieldInDarkCircle ? shieldSize * 0.64 : shieldSize,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => Icon(
        Icons.shield_rounded,
        color: AppTokens.amberCta,
        size: wrapShieldInDarkCircle ? shieldSize * 0.56 : shieldSize * 0.85,
      ),
    );
    if (!wrapShieldInDarkCircle) {
      return SizedBox(
        key: shieldKey,
        width: shieldSize,
        height: shieldSize,
        child: Center(child: image),
      );
    }
    return Container(
      key: shieldKey,
      width: shieldSize,
      height: shieldSize,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: AppTokens.navyCanvasMid,
        boxShadow: [
          BoxShadow(color: Color(0x55000000), blurRadius: 8, offset: Offset(0, 3)),
        ],
      ),
      alignment: Alignment.center,
      child: image,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!showSenderAvatar) {
      return SizedBox(
        width: shieldSize + 4,
        height: shieldSize + 4,
        child: Center(
          child: Transform.rotate(
            angle: -0.18,
            child: _buildShieldMark(),
          ),
        ),
      );
    }

    final overlapOffset = wrapShieldInDarkCircle ? shieldSize * 0.48 : shieldSize * 0.54;
    final totalWidth = overlapOffset + avatarSize + 6;
    final totalHeight = (avatarSize > shieldSize ? avatarSize : shieldSize) + 8;

    return SizedBox(
      width: totalWidth,
      height: totalHeight,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.centerLeft,
        children: [
          Positioned(
            left: 1,
            top: (totalHeight - shieldSize) / 2 - 1,
            child: Transform.rotate(
              angle: wrapShieldInDarkCircle ? -0.26 : -0.22,
              child: _buildShieldMark(),
            ),
          ),
          Positioned(
            left: overlapOffset,
            top: (totalHeight - avatarSize) / 2 + 1,
            child: Transform.rotate(
              angle: 0.11,
              child: Container(
                key: avatarKey,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(color: Color(0x52000000), blurRadius: 8, offset: Offset(0, 3)),
                  ],
                ),
                child: CommensysAvatar(
                  avatarData: avatarData,
                  identityKey: identityKey,
                  avatarColorHex: avatarColorHex,
                  size: avatarSize,
                  borderWidth: wrapShieldInDarkCircle ? 1.5 : 1.0,
                  borderColor: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
