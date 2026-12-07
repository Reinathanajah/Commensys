import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// User-targeted incoming Event notification switch with bare filled blue icon and light-blue/navy ON state.
class ProfileAppToggles extends StatelessWidget {
  final bool isNotificationOn;
  final ValueChanged<bool> onNotificationToggled;

  const ProfileAppToggles({
    super.key,
    required this.isNotificationOn,
    required this.onNotificationToggled,
  });

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Semantics(
        toggled: isNotificationOn,
        label: 'Notification',
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: InkWell(
            onTap: () => onNotificationToggled(!isNotificationOn),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  const SizedBox(
                    width: 28,
                    child: Icon(Icons.notifications_rounded, size: 22, color: AppTokens.royalBlueAccent),
                  ),
                  const SizedBox(width: 11),
                  const Expanded(
                    child: Text(
                      'Notification',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Switch(
                    key: const Key('toggle_app_notification'),
                    value: isNotificationOn,
                    activeThumbColor: AppTokens.navyCanvasTop,
                    activeTrackColor: const Color(0xFFBFDBFE),
                    inactiveThumbColor: Colors.white,
                    inactiveTrackColor: const Color(0xFF64748B),
                    trackOutlineColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected) ? AppTokens.navyCanvasMid : const Color(0xFF475569),
                    ),
                    onChanged: onNotificationToggled,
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
