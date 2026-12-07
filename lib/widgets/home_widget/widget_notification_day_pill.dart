import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

/// Scoped sticky date/start-time pill adapted from Kalceria ChatMessageThread.
class WidgetNotificationDayPill extends StatelessWidget {
  final String dayKey;
  final String label;

  const WidgetNotificationDayPill({super.key, required this.dayKey, required this.label});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      label: 'Penanda hari chat: $label',
      child: Container(
        key: Key('widget_day_divider_$dayKey'),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xF5FFFFFF),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppTokens.navyCanvasTop, width: 1.0),
          boxShadow: const [BoxShadow(color: Color(0x28000000), blurRadius: 8, offset: Offset(0, 2))],
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontFamily: 'Arial', color: Colors.black, fontSize: 10.5, fontWeight: FontWeight.w700, height: 1.15,
          ),
        ),
      ),
    );
  }
}

/// Floating circular jump-to-latest button shown when user scrolls upward into past notifications.
class WidgetNotificationScrollBottomButton extends StatelessWidget {
  final VoidCallback onPressed;

  const WidgetNotificationScrollBottomButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Ke pesan terbaru',
      child: Material(
        color: Colors.white,
        shape: const CircleBorder(side: BorderSide(color: AppTokens.cardBorderSoft, width: 1.5)),
        elevation: 4,
        child: InkWell(
          key: const Key('widget_notification_scroll_bottom_btn'),
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: const SizedBox(
            width: 44,
            height: 44,
            child: Icon(Icons.keyboard_arrow_down_rounded, color: AppTokens.navyCanvasTop, size: 24),
          ),
        ),
      ),
    );
  }
}
