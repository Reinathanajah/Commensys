/// Structured metadata attached to Admin-triggered, Recommended & Peer-User one-way notifications.
class WidgetNotificationAdminMeta {
  final String kind, eventTitle, newValue, previousStatus, publishedAt, publishedNoWib, elapsedText, reason;
  final String? previousValue, currentStatus;
  final int elapsedSeconds;

  const WidgetNotificationAdminMeta({
    required this.kind,
    required this.eventTitle,
    required this.newValue,
    this.previousValue,
    required this.previousStatus,
    this.currentStatus,
    required this.publishedAt,
    required this.publishedNoWib,
    required this.elapsedSeconds,
    required this.elapsedText,
    required this.reason,
  });

  factory WidgetNotificationAdminMeta.fromMap(Map<String, dynamic> map) {
    final rawElapsed = map['elapsed_seconds'];
    final elapsedSec = rawElapsed is num ? rawElapsed.toInt() : (int.tryParse('$rawElapsed') ?? 0);
    final rawCurrent = map['current_status']?.toString().trim() ?? '';
    return WidgetNotificationAdminMeta(
      kind: '${map['kind'] ?? ''}'.trim(),
      eventTitle: '${map['event_title'] ?? map['title'] ?? 'Laporan Insiden'}'.trim(),
      newValue: '${map['new_value'] ?? ''}'.trim(),
      previousValue: map['previous_value']?.toString(),
      previousStatus: '${map['previous_status'] ?? 'broadcast'}'.trim(),
      currentStatus: rawCurrent.isEmpty ? null : rawCurrent,
      publishedAt: '${map['published_at'] ?? ''}'.trim(),
      publishedNoWib: '${map['published_no_wib'] ?? ''}'.trim(),
      elapsedSeconds: elapsedSec < 0 ? 0 : elapsedSec,
      elapsedText: '${map['elapsed_text'] ?? ''}'.trim(),
      reason: '${map['reason'] ?? ''}'.trim(),
    );
  }

  String buildLeadText() => switch (kind) {
        'admin_event_purged' => 'Sistem membatalkan Event anda :',
        'admin_status_adjusted' => 'Sistem telah mengubah Event anda yang bernama $eventTitle menjadi $newValue',
        _ => 'Sistem telah mengubah Triase Event anda bernama $eventTitle menjadi $newValue',
      };
}

/// Structured metadata attached to Recommended / Offered events in one-way widget chatbox bubbles.
class WidgetNotificationRecommendationMeta {
  final String eventTitle, publishedAt, publishedNoWib, elapsedText, lastProcess, category, triage;
  final String? categoryLabel, aiSuggestedUrgency;
  final int elapsedSeconds, matchPercent;
  final bool isOffered;

  const WidgetNotificationRecommendationMeta({
    required this.eventTitle,
    required this.publishedAt,
    required this.publishedNoWib,
    required this.elapsedSeconds,
    required this.elapsedText,
    required this.lastProcess,
    required this.category,
    this.categoryLabel,
    required this.triage,
    this.aiSuggestedUrgency,
    required this.matchPercent,
    this.isOffered = false,
  });

  factory WidgetNotificationRecommendationMeta.fromMap(Map<String, dynamic> map) {
    final rawElapsed = map['elapsed_seconds'];
    final elapsedSec = rawElapsed is num ? rawElapsed.toInt() : (int.tryParse('$rawElapsed') ?? 0);
    final rawPct = map['match_percent'];
    final pct = (rawPct is num ? rawPct.round() : (int.tryParse('$rawPct') ?? 0)).clamp(0, 100);
    final rawCatLabel = map['category_label']?.toString().trim() ?? '';
    final rawAiUrg = map['ai_suggested_urgency']?.toString().trim() ?? '';
    return WidgetNotificationRecommendationMeta(
      eventTitle: '${map['event_title'] ?? map['title'] ?? 'Laporan Insiden'}'.trim(),
      publishedAt: '${map['published_at'] ?? ''}'.trim(),
      publishedNoWib: '${map['published_no_wib'] ?? ''}'.trim(),
      elapsedSeconds: elapsedSec < 0 ? 0 : elapsedSec,
      elapsedText: '${map['elapsed_text'] ?? ''}'.trim(),
      lastProcess: '${map['last_process'] ?? map['status'] ?? 'broadcast'}'.trim(),
      category: '${map['category'] ?? 'other'}'.trim(),
      categoryLabel: rawCatLabel.isEmpty ? null : rawCatLabel,
      triage: '${map['triage'] ?? map['urgency'] ?? (rawAiUrg.isNotEmpty ? rawAiUrg : 'P3')}'.trim(),
      aiSuggestedUrgency: rawAiUrg.isEmpty ? null : rawAiUrg,
      matchPercent: pct,
      isOffered: map['is_offered'] == true,
    );
  }
}

/// Structured metadata for peer-user volunteer accept (green) & cancellation (red) chatbox entries.
class WidgetNotificationUserMeta {
  final String kind, actorName, eventTitle;
  final String? note;

  const WidgetNotificationUserMeta({
    required this.kind,
    required this.actorName,
    required this.eventTitle,
    this.note,
  });

  bool get isAccepted => kind == 'volunteer_accepted';

  factory WidgetNotificationUserMeta.fromMap(Map<String, dynamic> map) {
    final rawNote = map['note']?.toString().trim() ?? '';
    return WidgetNotificationUserMeta(
      kind: '${map['kind'] ?? 'volunteer_accepted'}'.trim(),
      actorName: '${map['actor_name'] ?? map['volunteer_name'] ?? 'Relawan Commensys'}'.trim(),
      eventTitle: '${map['event_title'] ?? map['title'] ?? 'Laporan Insiden'}'.trim(),
      note: rawNote.isEmpty ? null : rawNote,
    );
  }
}

/// Structured metadata for System Commensys moderation report responses delivered to notifications.
class WidgetNotificationReportMeta {
  final String reportId, reason, adminResponse, recipientRole, recipientUserId;

  const WidgetNotificationReportMeta({
    required this.reportId,
    required this.reason,
    required this.adminResponse,
    required this.recipientRole,
    required this.recipientUserId,
  });

  factory WidgetNotificationReportMeta.fromMap(Map<String, dynamic> map) => WidgetNotificationReportMeta(
        reportId: '${map['report_id'] ?? ''}'.trim(),
        reason: '${map['reason'] ?? ''}'.trim(),
        adminResponse: '${map['admin_response'] ?? ''}',
        recipientRole: '${map['recipient_role'] ?? 'reporter'}'.trim(),
        recipientUserId: '${map['recipient_user_id'] ?? ''}'.trim(),
      );
}
