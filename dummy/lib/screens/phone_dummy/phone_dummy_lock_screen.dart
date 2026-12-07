import 'dart:async';

import 'package:commencys/services/calls/call_models.dart';
import 'package:commencys/services/calls/call_signaling_controller.dart';
import 'package:commencys/services/notifications/widget_notification_models.dart';
import 'package:commencys/widgets/calls/call_system_notification_banner.dart';
import 'package:commencys/widgets/home_widget/envelope_system_notification_banner.dart';
import 'package:flutter/material.dart';

const List<String> _idWeekdays = ['Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu', 'Minggu'];
const List<String> _idMonths = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];

/// Authentic Mobile OS Lock Screen inside `dummy/` hosting live Call & Envelope notification stack.
class PhoneDummyLockScreen extends StatefulWidget {
  final List<WidgetNotificationMessage> trayMessages;
  final CallSignalingController? calls;
  final VoidCallback onUnlock;
  final VoidCallback onOpenEnvelope;
  final VoidCallback onClearAll;

  const PhoneDummyLockScreen({
    super.key,
    required this.trayMessages,
    this.calls,
    required this.onUnlock,
    required this.onOpenEnvelope,
    required this.onClearAll,
  });

  @override
  State<PhoneDummyLockScreen> createState() => _PhoneDummyLockScreenState();
}

class _PhoneDummyLockScreenState extends State<PhoneDummyLockScreen> {
  Timer? _clockTimer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    final isTest = WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');
    if (!isTest) {
      _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _now = DateTime.now());
      });
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  String _formatClock(DateTime dt) =>
      '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

  String _formatDate(DateTime dt) =>
      '${_idWeekdays[(dt.weekday - 1).clamp(0, 6)]}, ${dt.day} ${_idMonths[(dt.month - 1).clamp(0, 11)]}';

  @override
  Widget build(BuildContext context) {
    final activeCall = widget.calls?.activeCall;
    final hasIncomingCall = widget.calls?.phase == CallPhase.ringingIn && activeCall != null;

    return GestureDetector(
      key: const Key('phone_dummy_lock_screen'),
      behavior: HitTestBehavior.opaque,
      onVerticalDragEnd: (details) {
        if ((details.primaryVelocity ?? 0) < -240) widget.onUnlock();
      },
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF060B18), Color(0xFF0E1C36), Color(0xFF091225)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.lock_rounded, color: Color(0xFFCBD5E1), size: 15),
                        SizedBox(width: 6),
                        Text(
                          'Lock Screen',
                          style: TextStyle(
                            fontFamily: 'Arial',
                            color: Color(0xFFCBD5E1),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text(
                      _formatClock(_now),
                      key: const Key('phone_dummy_lock_clock'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: 'Arial',
                        color: Colors.white,
                        fontSize: 58,
                        fontWeight: FontWeight.w300,
                        letterSpacing: 1.5,
                        height: 1.0,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _formatDate(_now),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: 'Arial',
                        color: Color(0xFFCBD5E1),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Expanded(
                      child: (widget.trayMessages.isEmpty && !hasIncomingCall)
                          ? const Center(
                              child: Text(
                                'Belum ada notifikasi di layar kunci',
                                style: TextStyle(
                                  fontFamily: 'Arial',
                                  color: Color(0xFF64748B),
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            )
                          : ListView(
                              key: const Key('phone_dummy_lock_notifications'),
                              children: [
                                if (hasIncomingCall) ...[
                                  CallSystemNotificationBanner(
                                    session: activeCall,
                                    onAccept: () {
                                      widget.onUnlock();
                                      widget.calls?.acceptIncomingCall();
                                    },
                                    onDecline: () => widget.calls?.endOrRejectCall(),
                                  ),
                                  const SizedBox(height: 10),
                                ],
                                for (final msg in widget.trayMessages) ...[
                                  EnvelopeSystemNotificationBanner(
                                    message: msg,
                                    onOpenEnvelope: () {
                                      widget.onUnlock();
                                      widget.onOpenEnvelope();
                                    },
                                  ),
                                  const SizedBox(height: 8),
                                ],
                                if (widget.trayMessages.isNotEmpty)
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton(
                                      key: const Key('phone_dummy_lock_clear_btn'),
                                      onPressed: widget.onClearAll,
                                      child: const Text(
                                        'Bersihkan',
                                        style: TextStyle(
                                          fontFamily: 'Arial',
                                          color: Color(0xFFA8B5C8),
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                    ),
                    const SizedBox(height: 10),
                    InkWell(
                      key: const Key('phone_dummy_unlock_btn'),
                      onTap: widget.onUnlock,
                      borderRadius: BorderRadius.circular(999),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.keyboard_arrow_up_rounded, color: Color(0xFFCBD5E1), size: 20),
                            const Text(
                              'Geser ke atas atau ketuk untuk membuka',
                              style: TextStyle(
                                fontFamily: 'Arial',
                                color: Color(0xFFCBD5E1),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Container(
                              width: 112,
                              height: 4,
                              decoration: BoxDecoration(
                                color: const Color(0x99FFFFFF),
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
