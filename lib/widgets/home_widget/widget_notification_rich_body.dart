import 'package:flutter/material.dart';

import '../../services/notifications/widget_notification_models.dart';
import 'widget_live_elapsed_row.dart';
import 'widget_notification_rec_body.dart';
import 'widget_notification_report_body.dart';
import 'widget_notification_style_resolver.dart';
import 'widget_notification_user_body.dart';

/// Renders built-in Admin, Recommended & Peer-User templates and plain system messages in pure black text.
class WidgetNotificationRichBody extends StatelessWidget {
  final WidgetNotificationMessage message;
  final bool eventFinished;
  final DateTime Function()? nowProvider;
  final bool tickInTests;

  const WidgetNotificationRichBody({
    super.key,
    required this.message,
    this.eventFinished = false,
    this.nowProvider,
    this.tickInTests = false,
  });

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
    if (message.userMeta != null) {
      return WidgetNotificationUserBody(message: message);
    }
    if (message.recMeta != null) {
      return WidgetNotificationRecBody(
        message: message,
        eventFinished: eventFinished,
        nowProvider: nowProvider,
        tickInTests: tickInTests,
      );
    }
    if (message.reportMeta != null) {
      return WidgetNotificationReportBody(message: message);
    }
    final meta = message.adminMeta;
    if (meta == null) {
      return _buildPlainTextOrLiveElapsed();
    }
    final effectiveStatus = (meta.currentStatus != null && meta.currentStatus!.isNotEmpty)
        ? meta.currentStatus!
        : (meta.kind == 'admin_status_adjusted' ? meta.newValue : meta.previousStatus);
    return Column(
      key: Key('widget_admin_template_${meta.kind}_${message.incidentId}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildHeadline(meta),
        const SizedBox(height: 6),
        if (meta.kind == 'admin_event_purged') _buildMetaRow('Nama', meta.eventTitle),
        _buildMetaRow(
          'Waktu Terbit',
          meta.publishedNoWib.isNotEmpty
              ? meta.publishedNoWib
              : formatPublishedNoWib(meta.publishedAt, tzOffsetMinutes: message.tzOffsetMinutes),
        ),
        WidgetLiveElapsedRow(
          key: Key('widget_admin_elapsed_${meta.kind}_${message.incidentId}'),
          publishedAtIso: meta.publishedAt,
          fallbackSeconds: meta.elapsedSeconds,
          fallbackText: meta.elapsedText,
          status: effectiveStatus,
          forceFrozen: eventFinished || meta.kind == 'admin_event_purged',
          nowProvider: nowProvider,
          tickInTests: tickInTests,
        ),
        _buildMetaRow('Proses Terakhir', resolveAppStatusDisplay(meta.previousStatus).label),
        _buildMetaRow('Alasan', meta.reason),
      ],
    );
  }

  Widget _buildPlainTextOrLiveElapsed() {
    final lines = message.text.split('\n');
    final hasElapsed = lines.any((line) => parsePlainElapsedLine(line) != null);
    if (!hasElapsed) {
      return Text(message.text, style: _baseBlack);
    }
    final frozen = eventFinished || isTerminalNotificationMessage(message);
    var elapsedIdx = 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final line in lines)
          if (parsePlainElapsedLine(line) case final parsed?)
            WidgetLiveElapsedRow(
              key: Key('widget_plain_elapsed_${message.id}_${elapsedIdx++}'),
              label: parsed.label,
              publishedAtIso: message.createdAt.toUtc().subtract(Duration(seconds: parsed.seconds)).toIso8601String(),
              fallbackSeconds: parsed.seconds,
              fallbackText: parsed.rawValue,
              status: frozen ? 'resolved' : 'broadcast',
              forceFrozen: frozen,
              nowProvider: nowProvider,
              tickInTests: tickInTests,
            )
          else if (line.trim().isNotEmpty)
            Text(line, style: _baseBlack),
      ],
    );
  }

  Widget _buildHeadline(WidgetNotificationAdminMeta meta) {
    if (meta.kind == 'admin_event_purged') {
      return Text.rich(
        TextSpan(
          style: _baseBlack,
          children: [
            const TextSpan(text: 'Sistem '),
            TextSpan(
              text: 'membatalkan',
              style: _boldBlack.copyWith(color: const Color(0xFFB42318)),
            ),
            const TextSpan(text: ' Event anda :'),
          ],
        ),
      );
    }
    if (meta.kind == 'admin_status_adjusted') {
      final statusDisplay = resolveAppStatusDisplay(meta.newValue);
      return Text.rich(
        TextSpan(
          style: _baseBlack,
          children: [
            const TextSpan(text: 'Sistem telah mengubah Event anda yang bernama '),
            TextSpan(text: meta.eventTitle, style: _boldBlack),
            const TextSpan(text: ' menjadi '),
            TextSpan(
              text: statusDisplay.label,
              style: _boldBlack.copyWith(color: statusDisplay.color),
            ),
          ],
        ),
      );
    }
    final triageDisplay = resolveAppTriageDisplay(meta.newValue);
    return Text.rich(
      TextSpan(
        style: _baseBlack,
        children: [
          const TextSpan(text: 'Sistem telah mengubah Triase Event anda bernama '),
          TextSpan(text: meta.eventTitle, style: _boldBlack),
          const TextSpan(text: ' menjadi '),
          TextSpan(
            text: triageDisplay.label,
            style: _boldBlack.copyWith(color: triageDisplay.color),
          ),
        ],
      ),
    );
  }

  Widget _buildMetaRow(String keyLabel, String value) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text.rich(
        TextSpan(
          style: _baseBlack.copyWith(fontSize: 12.2, height: 1.32),
          children: [
            TextSpan(
              text: '$keyLabel : ',
              style: _boldBlack.copyWith(fontSize: 12.2, height: 1.32),
            ),
            TextSpan(text: value),
          ],
        ),
      ),
    );
  }
}
