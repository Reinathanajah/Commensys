import 'package:commencys/services/calls/call_models.dart';
import 'package:commencys/services/calls/call_signaling_controller.dart';
import 'package:commencys/services/notifications/widget_notification_models.dart';
import 'package:commencys/widgets/calls/call_system_notification_banner.dart';
import 'package:commencys/widgets/home_widget/envelope_system_notification_banner.dart';
import 'package:flutter/material.dart';

/// Pull-down Mobile OS Notification Shade mirroring native Android/iOS notification drawer behavior.
class PhoneDummyNotificationShade extends StatelessWidget {
  final List<WidgetNotificationMessage> trayMessages;
  final CallSignalingController? calls;
  final String? username;
  final VoidCallback onClose;
  final VoidCallback onOpenEnvelope;
  final VoidCallback onClearAll;
  final VoidCallback onSwitchAccount;

  const PhoneDummyNotificationShade({
    super.key,
    required this.trayMessages,
    this.calls,
    this.username,
    required this.onClose,
    required this.onOpenEnvelope,
    required this.onClearAll,
    required this.onSwitchAccount,
  });

  @override
  Widget build(BuildContext context) {
    final activeCall = calls?.activeCall;
    final hasIncomingCall = calls?.phase == CallPhase.ringingIn && activeCall != null;

    return Material(
      key: const Key('phone_dummy_notification_shade'),
      color: const Color(0xEC070D1A),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Bilah Notifikasi',
                          style: TextStyle(
                            fontFamily: 'Arial',
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (username != null && username!.trim().isNotEmpty)
                        TextButton.icon(
                          onPressed: onSwitchAccount,
                          icon: const Icon(Icons.switch_account_rounded, size: 15, color: Color(0xFF93C5FD)),
                          label: Text(
                            '@${username!.trim()}',
                            style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFDBEAFE), fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                        ),
                      IconButton(
                        key: const Key('phone_dummy_shade_close_btn'),
                        tooltip: 'Tutup bilah notifikasi',
                        onPressed: onClose,
                        icon: const Icon(Icons.keyboard_arrow_up_rounded, color: Colors.white, size: 24),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: (trayMessages.isEmpty && !hasIncomingCall)
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.notifications_none_rounded, color: Color(0xFF64748B), size: 42),
                                const SizedBox(height: 10),
                                const Text(
                                  'Belum ada notifikasi baru di bilah perangkat',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontFamily: 'Arial', color: Color(0xFFCBD5E1), fontSize: 13.5, fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  'Semua aktivitas App, relawan masuk/keluar event, pesan Admin/System, dan panggilan akan masuk otomatis di sini.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontFamily: 'Arial', color: Color(0xFF94A3B8), fontSize: 12, height: 1.4),
                                ),
                                const SizedBox(height: 14),
                                OutlinedButton.icon(
                                  onPressed: () {
                                    onClose();
                                    onOpenEnvelope();
                                  },
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    side: const BorderSide(color: Color(0x5593C5FD)),
                                  ),
                                  icon: const Icon(Icons.mail_rounded, size: 16),
                                  label: const Text('Buka Envelope Commensys'),
                                ),
                              ],
                            ),
                          )
                        : ListView(
                            children: [
                              if (hasIncomingCall) ...[
                                const Padding(
                                  padding: EdgeInsets.only(left: 4, bottom: 6),
                                  child: Text(
                                    'PANGGILAN EVENT (TERPISAH)',
                                    style: TextStyle(fontFamily: 'Arial', color: Color(0xFF93C5FD), fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.6),
                                  ),
                                ),
                                CallSystemNotificationBanner(
                                  session: activeCall,
                                  onAccept: () {
                                    onClose();
                                    calls?.acceptIncomingCall();
                                  },
                                  onDecline: () => calls?.endOrRejectCall(),
                                ),
                                const SizedBox(height: 14),
                              ],
                              if (trayMessages.isNotEmpty) ...[
                                Padding(
                                  padding: const EdgeInsets.only(left: 4, bottom: 6),
                                  child: Text(
                                    'COMMENSYS ENVELOPE (${trayMessages.length})',
                                    style: const TextStyle(fontFamily: 'Arial', color: Color(0xFF93C5FD), fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.6),
                                  ),
                                ),
                                for (final msg in trayMessages) ...[
                                  EnvelopeSystemNotificationBanner(
                                    message: msg,
                                    onOpenEnvelope: () {
                                      onClose();
                                      onOpenEnvelope();
                                    },
                                  ),
                                  const SizedBox(height: 10),
                                ],
                              ],
                            ],
                          ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Flexible(
                        child: TextButton.icon(
                          onPressed: () {
                            onClose();
                            onOpenEnvelope();
                          },
                          icon: const Icon(Icons.mail_outline_rounded, size: 16, color: Color(0xFF93C5FD)),
                          label: const Text(
                            'Buka Envelope',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const Spacer(),
                      if (trayMessages.isNotEmpty)
                        Flexible(
                          child: TextButton(
                            key: const Key('phone_dummy_shade_clear_btn'),
                            onPressed: onClearAll,
                            child: const Text(
                              'Hapus Semua',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontFamily: 'Arial', color: Color(0xFFFCA5A5), fontSize: 12.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                    ],
                  ),
                  Center(
                    child: Container(
                      width: 44,
                      height: 4,
                      margin: const EdgeInsets.only(top: 4),
                      decoration: BoxDecoration(
                        color: const Color(0x66CBD5E1),
                        borderRadius: BorderRadius.circular(999),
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
}
