import 'package:flutter/material.dart';

import '../../services/notifications/widget_notification_models.dart';

/// Renders System Commensys moderation report responses: Bold Black ID, Italic Quoted Reason, Red Non-Bold Reply.
class WidgetNotificationReportBody extends StatelessWidget {
  final WidgetNotificationMessage message;

  const WidgetNotificationReportBody({super.key, required this.message});

  static const TextStyle _baseBlack = TextStyle(
    fontFamily: 'Arial',
    color: Colors.black,
    fontSize: 13,
    height: 1.35,
    fontWeight: FontWeight.w400,
  );
  static const TextStyle _boldBlack = TextStyle(
    fontFamily: 'Arial',
    color: Colors.black,
    fontSize: 13,
    height: 1.35,
    fontWeight: FontWeight.w700,
  );

  @override
  Widget build(BuildContext context) {
    final meta = message.reportMeta!;
    return Column(
      key: Key('widget_report_template_${message.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text.rich(
          TextSpan(
            style: _baseBlack,
            children: [
              const TextSpan(text: 'Mengenai Laporan '),
              TextSpan(text: meta.reportId, style: _boldBlack),
            ],
          ),
        ),
        const SizedBox(height: 3),
        Text.rich(
          TextSpan(
            style: _baseBlack.copyWith(fontSize: 12.5, height: 1.32),
            children: [
              const TextSpan(text: 'Alasan : '),
              TextSpan(
                text: '"${meta.reason}"',
                style: _baseBlack.copyWith(fontSize: 12.5, height: 1.32, fontStyle: FontStyle.italic),
              ),
            ],
          ),
        ),
        if (meta.adminResponse.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            meta.adminResponse,
            key: Key('widget_report_response_${message.id}'),
            style: const TextStyle(
              fontFamily: 'Arial',
              color: Color(0xFFB42318),
              fontSize: 13,
              height: 1.35,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ],
    );
  }
}
