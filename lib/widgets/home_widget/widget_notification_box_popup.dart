import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/notifications/widget_notification_controller.dart';
import '../../theme/app_tokens.dart';
import '../auth/widgets/commensys_canvas_backdrop.dart';
import '../profile/profile_motion.dart';
import 'widget_notification_thread_view.dart';

/// Pops up the One-Way Notification Container Box directly over the Mobile Home Page.
Future<void> openWidgetNotificationBoxPopup(BuildContext context, {required WidgetNotificationController controller}) {
  if (controller.api != null) unawaited(controller.syncFromBackend(silent: controller.messages.isNotEmpty));
  controller.markNotificationsSeen();
  return showProfileGenieDialog<void>(
    context,
    barrierLabel: 'Kotak Notifikasi Commensys',
    builder: (_) => WidgetNotificationBoxDialog(controller: controller),
  );
}

class WidgetNotificationBoxDialog extends StatelessWidget {
  final WidgetNotificationController controller;

  const WidgetNotificationBoxDialog({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final compact = media.size.width < 360;
    final maxDialogHeight = media.size.height * 0.72;
    final maxThreadHeight = (maxDialogHeight - 66).clamp(180.0, 960.0);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: EdgeInsets.symmetric(horizontal: compact ? 12 : 20, vertical: 20),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 440, maxHeight: maxDialogHeight),
        child: Container(
          key: const Key('widget_notification_container_box'),
          decoration: BoxDecoration(gradient: AppTokens.brandCanvasGradient, borderRadius: BorderRadius.circular(20)),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              const Positioned.fill(child: IgnorePointer(child: CommensysCanvasBackdrop(child: SizedBox.expand()))),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
                    child: Row(
                      children: [
                        const Icon(Icons.mail_rounded, color: Colors.white, size: 20),
                        const SizedBox(width: 9),
                        const Expanded(
                          child: Text(
                            'Notifikasi',
                            style: TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                        ),
                        IconButton(
                          key: const Key('widget_notification_close_btn'),
                          tooltip: 'Tutup notifikasi',
                          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: const Icon(Icons.close_rounded, color: Colors.white, size: 21),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: ListenableBuilder(
                      listenable: controller,
                      builder: (context, _) => _buildBody(maxThreadHeight),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(double maxThreadHeight) {
    if (controller.isLoading && controller.messages.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 36, horizontal: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white)),
            SizedBox(height: 12),
            Text('Memuat notifikasi terbaru...', style: TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 13)),
          ],
        ),
      );
    }
    if (controller.errorMessage != null && controller.messages.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(controller.errorMessage!, textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFFECACA), fontSize: 13)),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => controller.syncFromBackend(),
              style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white), minimumSize: const Size(120, 44)),
              child: const Text('Coba Lagi', style: TextStyle(fontFamily: 'Arial', fontSize: 13)),
            ),
          ],
        ),
      );
    }
    if (controller.messages.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 34, horizontal: 22),
        child: Text(
          'Belum ada notifikasi masuk dari sistem atau warga sekitar.',
          key: Key('widget_notification_empty_state'),
          textAlign: TextAlign.center,
          style: TextStyle(fontFamily: 'Arial', color: Color(0xFFDCEAFE), fontSize: 13),
        ),
      );
    }
    final estimatedHeight = (controller.messages.length * 190.0 + 76.0).clamp(220.0, maxThreadHeight);
    return SizedBox(
      height: estimatedHeight,
      child: WidgetNotificationThreadView(messages: controller.messages),
    );
  }
}
