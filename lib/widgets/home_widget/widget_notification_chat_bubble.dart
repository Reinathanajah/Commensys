import 'package:flutter/material.dart';

import '../../services/notifications/widget_notification_models.dart';
import '../profile/commensys_avatar.dart';
import 'widget_notification_rich_body.dart';

/// One-way pale-blue borderless chatbox with mini circle avatar, pure-black template text, and bottom-right timestamp.
class WidgetNotificationChatBubble extends StatelessWidget {
  final WidgetNotificationMessage message;
  final bool eventFinished;
  final DateTime Function()? nowProvider;
  final bool tickInTests;

  const WidgetNotificationChatBubble({
    super.key,
    required this.message,
    this.eventFinished = false,
    this.nowProvider,
    this.tickInTests = false,
  });

  @override
  Widget build(BuildContext context) {
    final isSystem = message.senderType == WidgetNotificationSenderType.system;
    final disableMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    final row = Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildMiniAvatar(isSystem),
          const SizedBox(width: 9),
          Expanded(
            child: Container(
              key: Key('widget_chatbox_${message.id}'),
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 7),
              decoration: const BoxDecoration(
                color: Color(0xFFDBEAFE),
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(4),
                  topRight: Radius.circular(14),
                  bottomLeft: Radius.circular(14),
                  bottomRight: Radius.circular(14),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    message.senderName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Arial',
                      color: Colors.black,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  WidgetNotificationRichBody(
                    message: message,
                    eventFinished: eventFinished,
                    nowProvider: nowProvider,
                    tickInTests: tickInTests,
                  ),
                  const SizedBox(height: 5),
                  Align(
                    alignment: Alignment.bottomRight,
                    child: Text(
                      message.timestampLabel,
                      key: Key('widget_chatbox_timestamp_${message.id}'),
                      style: const TextStyle(
                        fontFamily: 'Arial',
                        color: Colors.black,
                        fontSize: 9.5,
                        height: 1.0,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    if (disableMotion) return row;
    return TweenAnimationBuilder<double>(
      key: ValueKey('anim_${message.id}'),
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      builder: (_, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, (1 - t) * 6), child: child),
      ),
      child: row,
    );
  }

  Widget _buildMiniAvatar(bool isSystem) {
    if (isSystem) {
      return Container(
        key: Key('widget_chat_system_avatar_${message.id}'),
        width: 34,
        height: 34,
        decoration: const BoxDecoration(color: Color(0xFF10326E), shape: BoxShape.circle),
        padding: const EdgeInsets.all(5),
        child: ClipOval(
          child: Image.asset(
            message.senderAvatarAsset ?? kCommensysSystemAvatarAsset,
            width: 24,
            height: 24,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const Icon(Icons.shield_rounded, color: Colors.white, size: 18),
          ),
        ),
      );
    }
    return Semantics(
      image: true,
      label: 'Avatar ${message.senderName}',
      child: KeyedSubtree(
        key: Key('widget_chat_user_avatar_${message.id}'),
        child: CommensysAvatar(
          avatarData: message.senderAvatarData,
          identityKey: message.senderId,
          avatarColorHex: message.senderAvatarColor,
          size: 34,
          borderWidth: 1.5,
          borderColor: Colors.white,
        ),
      ),
    );
  }
}
