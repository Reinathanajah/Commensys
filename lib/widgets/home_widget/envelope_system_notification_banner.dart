import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../services/notifications/envelope_notification_formatter.dart';
import '../../services/notifications/widget_notification_models.dart';
import '../calls/notif_stacked_emblem.dart';

/// Minimal semi-transparent borderless OS notification bar card for Widget Envelope messages.
class EnvelopeSystemNotificationBanner extends StatefulWidget {
  final WidgetNotificationMessage message;
  final VoidCallback onOpenEnvelope;
  final VoidCallback? onDismiss;
  final DateTime Function()? nowProvider;
  final bool tickInTests;

  const EnvelopeSystemNotificationBanner({
    super.key,
    required this.message,
    required this.onOpenEnvelope,
    this.onDismiss,
    this.nowProvider,
    this.tickInTests = false,
  });

  @override
  State<EnvelopeSystemNotificationBanner> createState() => _EnvelopeSystemNotificationBannerState();
}

class _EnvelopeSystemNotificationBannerState extends State<EnvelopeSystemNotificationBanner> {
  static const double _timeFontSize = 11.5;
  static const double _headlineFontSize = 13.25;

  Timer? _clockTimer;
  String _relativeTime = '';

  @override
  void initState() {
    super.initState();
    _relativeTime = _computeRelativeTime();
    final isTest = WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');
    if (!isTest || widget.tickInTests) {
      _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        final next = _computeRelativeTime();
        if (next != _relativeTime) {
          setState(() => _relativeTime = next);
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant EnvelopeSystemNotificationBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.id != widget.message.id ||
        oldWidget.message.createdAt != widget.message.createdAt ||
        oldWidget.nowProvider != widget.nowProvider) {
      _relativeTime = _computeRelativeTime();
    }
  }

  String _computeRelativeTime() {
    final now = widget.nowProvider?.call() ?? DateTime.now();
    return formatEnvelopeRelativeTime(widget.message.createdAt, now: now);
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final summary = summarizeEnvelopeNotification(widget.message);
    final card = Material(
      key: const Key('envelope_os_notification_banner'),
      color: Colors.transparent,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: InkWell(
            key: const Key('envelope_os_notif_open_tap'),
            onTap: widget.onOpenEnvelope,
            borderRadius: BorderRadius.circular(18),
            child: Container(
              key: const Key('envelope_os_notif_surface'),
              padding: const EdgeInsets.fromLTRB(13, 10, 13, 11),
              decoration: BoxDecoration(
                color: const Color(0xB80B162C),
                borderRadius: BorderRadius.circular(18),
              ),
              clipBehavior: Clip.hardEdge,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      KeyedSubtree(
                        key: const Key('envelope_os_notif_logo'),
                        child: NotifStackedEmblem.envelope(
                          isSystemSender: summary.isSystemSender,
                          avatarData: widget.message.senderAvatarData,
                          identityKey: widget.message.senderId,
                          avatarColorHex: widget.message.senderAvatarColor,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _relativeTime,
                          key: const Key('envelope_os_notif_time'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'Arial',
                            color: Color(0xFFA8B5C8),
                            fontSize: _timeFontSize,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text.rich(
                    TextSpan(
                      style: const TextStyle(
                        fontFamily: 'Arial',
                        color: Color(0xFFE2E8F0),
                        fontSize: _headlineFontSize,
                        fontWeight: FontWeight.w400,
                        height: 1.25,
                      ),
                      children: [
                        const TextSpan(text: 'Pesan baru dari '),
                        TextSpan(
                          text: summary.senderDisplayName,
                          style: const TextStyle(
                            fontFamily: 'Arial',
                            color: Colors.white,
                            fontSize: _headlineFontSize,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const TextSpan(text: ' pada Envelope'),
                      ],
                    ),
                    key: const Key('envelope_os_notif_title'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    summary.previewText,
                    key: const Key('envelope_os_notif_body'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Arial',
                      color: Color(0xFFCBD5E1),
                      fontSize: 12.2,
                      fontWeight: FontWeight.w400,
                      height: 1.32,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.onDismiss == null) return card;
    return Dismissible(
      key: ValueKey('envelope_dismiss_${widget.message.id}'),
      direction: DismissDirection.horizontal,
      onDismissed: (_) => widget.onDismiss?.call(),
      child: card,
    );
  }
}
