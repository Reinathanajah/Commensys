import 'package:commencys/services/notifications/widget_notification_models.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:flutter/material.dart';

/// Authentic Mobile OS top status bar hosting clock, live Envelope/Call tray icons, and shade trigger.
class PhoneDummyStatusBar extends StatelessWidget {
  final int trayCount;
  final bool isCallRinging;
  final VoidCallback onToggleShade;
  final VoidCallback? onLockDevice;

  const PhoneDummyStatusBar({
    super.key,
    required this.trayCount,
    required this.isCallRinging,
    required this.onToggleShade,
    this.onLockDevice,
  });

  String _clockLabel() {
    final now = DateTime.now();
    return '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const Key('phone_dummy_status_bar'),
      behavior: HitTestBehavior.opaque,
      onTap: onToggleShade,
      onVerticalDragEnd: (details) {
        if ((details.primaryVelocity ?? 0) > 120) onToggleShade();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0x66020617),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: const Color(0x28CBD5E1), width: 0.8),
        ),
        child: Row(
          children: [
            Text(
              _clockLabel(),
              style: const TextStyle(
                fontFamily: 'Arial',
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 8),
            if (isCallRinging) ...[
              Container(
                key: const Key('status_bar_call_icon'),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF15803D),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.phone_in_talk_rounded, color: Colors.white, size: 11),
                    SizedBox(width: 3),
                    Text(
                      'Call',
                      style: TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 5),
            ],
            if (trayCount > 0)
              Container(
                key: const Key('status_bar_envelope_tray_pill'),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTokens.royalBlueAccent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: Image.asset(
                        kCommensysSystemAvatarAsset,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Icon(Icons.mail_rounded, color: Colors.white, size: 11),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '$trayCount',
                      style: const TextStyle(
                        fontFamily: 'Arial',
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(width: 6),
            const Spacer(),
            if (onLockDevice != null) ...[
              InkWell(
                key: const Key('phone_dummy_lock_btn'),
                onTap: onLockDevice,
                borderRadius: BorderRadius.circular(999),
                child: const Padding(
                  padding: EdgeInsets.all(2),
                  child: Icon(Icons.lock_outline_rounded, color: Color(0xFFE2E8F0), size: 14),
                ),
              ),
              const SizedBox(width: 5),
            ],
            const Icon(Icons.wifi_rounded, color: Color(0xFFE2E8F0), size: 14),
            const SizedBox(width: 4),
            const Icon(Icons.battery_full_rounded, color: Color(0xFFE2E8F0), size: 15),
          ],
        ),
      ),
    );
  }
}
