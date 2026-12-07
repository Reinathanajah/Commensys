import 'package:flutter/material.dart';

import '../../services/notifications/widget_notification_models.dart';

/// Renders peer-user volunteer accept (bold green) & cancel/abandon (bold red) templates in pure black body text.
class WidgetNotificationUserBody extends StatelessWidget {
  final WidgetNotificationMessage message;

  const WidgetNotificationUserBody({super.key, required this.message});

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
    final meta = message.userMeta!;
    final isAccept = meta.isAccepted;
    final actionWord = isAccept ? 'menerima penawaran' : 'membatalkan';
    final actionColor = isAccept ? const Color(0xFF147236) : const Color(0xFFB42318);
    final note = (meta.note ?? '').trim();

    return Column(
      key: Key('widget_user_template_${meta.kind}_${message.incidentId}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text.rich(
          TextSpan(
            style: _baseBlack,
            children: [
              TextSpan(text: '${meta.actorName} telah '),
              TextSpan(
                text: actionWord,
                style: _boldBlack.copyWith(color: actionColor),
              ),
              const TextSpan(text: ' Event '),
              TextSpan(text: meta.eventTitle, style: _boldBlack),
            ],
          ),
        ),
        if (note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text.rich(
              TextSpan(
                style: _baseBlack.copyWith(fontSize: 12.2, height: 1.32),
                children: [
                  TextSpan(
                    text: 'Alasan : ',
                    style: _boldBlack.copyWith(fontSize: 12.2, height: 1.32),
                  ),
                  TextSpan(text: note),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
