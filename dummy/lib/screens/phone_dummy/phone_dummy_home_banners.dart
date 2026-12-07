import 'package:commencys/services/notifications/widget_notification_models.dart';
import 'package:commencys/widgets/home_widget/envelope_system_notification_banner.dart';
import 'package:flutter/material.dart';

/// Top banner slot on Phone Dummy HomeScreen hosting live Envelope heads-up notifications.
class PhoneDummyHomeBanners extends StatelessWidget {
  final WidgetNotificationMessage? activeMessage;
  final bool showEnvelopeBanner;
  final VoidCallback onOpenEnvelope;
  final VoidCallback onDismissEnvelope;

  const PhoneDummyHomeBanners({
    super.key,
    required this.activeMessage,
    required this.showEnvelopeBanner,
    required this.onOpenEnvelope,
    required this.onDismissEnvelope,
  });

  @override
  Widget build(BuildContext context) {
    final msg = activeMessage;
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      child: (showEnvelopeBanner && msg != null)
          ? Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: EnvelopeSystemNotificationBanner(
                message: msg,
                onOpenEnvelope: onOpenEnvelope,
                onDismiss: onDismissEnvelope,
              ),
            )
          : const SizedBox.shrink(),
    );
  }
}
