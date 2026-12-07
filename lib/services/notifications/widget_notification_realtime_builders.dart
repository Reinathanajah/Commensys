import 'widget_notification_models.dart';

String trimNotificationField(dynamic raw, [String fallback = '']) {
  if (raw == null) return fallback;
  final s = '$raw'.trim();
  return s.isEmpty ? fallback : s;
}

int? parseNotificationInt(dynamic raw) {
  if (raw is num) return raw.toInt();
  return raw == null ? null : int.tryParse('$raw');
}

Map<String, dynamic> asNotificationMap(dynamic raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};

Set<String> parseNotificationIdSet(dynamic raw) =>
    raw is List ? raw.map((e) => '$e'.trim()).toSet() : <String>{};

class IncidentRealtimeFrameCtx {
  final String type, uid, tid, reporterRef, title, status, ts;
  final int? tzOff;
  final DateTime now;
  final bool isOwnReport, isParticipant;
  final int topSeq;
  final Set<String> acceptedSet;

  const IncidentRealtimeFrameCtx({
    required this.type,
    required this.uid,
    required this.tid,
    required this.reporterRef,
    required this.title,
    required this.status,
    required this.tzOff,
    required this.now,
    required this.ts,
    required this.isOwnReport,
    required this.isParticipant,
    required this.topSeq,
    required this.acceptedSet,
  });
}

IncidentRealtimeFrameCtx buildIncidentFrameCtx(
  Map<String, dynamic> frame,
  String type,
  String uid,
  String tid,
) {
  final reporterRef = trimNotificationField(frame['reporter_ref']);
  final tzOff = parseNotificationInt(frame['tz_offset_minutes']);
  final now = DateTime.tryParse('${frame['updated_at'] ?? frame['created_at'] ?? ''}') ?? DateTime.now();
  final ts = WidgetNotificationMessage.formatLocalTime(now, tzOffsetMinutes: tzOff);
  final isOwnReport = uid.isEmpty || reporterRef == uid;
  final acceptedSet = parseNotificationIdSet(frame['accepted_volunteers'] ?? frame['accepted_volunteer_ids']);
  final acceptedBy = trimNotificationField(frame['accepted_by']);
  final isParticipant = isOwnReport || (uid.isNotEmpty && (acceptedSet.contains(uid) || acceptedBy == uid));
  return IncidentRealtimeFrameCtx(
    type: type,
    uid: uid,
    tid: tid,
    reporterRef: reporterRef,
    title: '${frame['title'] ?? 'Laporan Insiden'}'.trim(),
    status: '${frame['status'] ?? 'acknowledged'}'.trim(),
    tzOff: tzOff,
    now: now,
    ts: ts,
    isOwnReport: isOwnReport,
    isParticipant: isParticipant,
    topSeq: parseNotificationInt(frame['queue_seq']) ?? 0,
    acceptedSet: acceptedSet,
  );
}

WidgetNotificationMessage buildSystemNotificationMsg(
  String id,
  String tid,
  String text,
  DateTime at,
  String ts, {
  WidgetNotificationAdminMeta? meta,
  WidgetNotificationRecommendationMeta? recMeta,
  int seq = 0,
  int? tzOff,
}) =>
    WidgetNotificationMessage(
      id: id,
      incidentId: tid,
      senderType: WidgetNotificationSenderType.system,
      senderId: 'system:commensys',
      senderName: 'Commensys System',
      senderAvatarAsset: kCommensysSystemAvatarAsset,
      senderAvatarColor: '#10326E',
      text: text,
      createdAt: at,
      timestampLabel: ts,
      adminMeta: meta,
      recMeta: recMeta,
      queueSeq: seq,
      tzOffsetMinutes: tzOff,
    );

WidgetNotificationMessage buildRecommendationSystemMsg(
  Map<String, dynamic> frame,
  IncidentRealtimeFrameCtx ctx, {
  required bool isOffered,
}) {
  final sm = asNotificationMap(frame['survey_match']);
  final rawScore = sm['score'] ?? frame['score'];
  final scoreNum = rawScore is num ? rawScore.toDouble() : (isOffered ? 1.0 : 0.0);
  final pct = (scoreNum * 100).round().clamp(0, 100);
  final st = asNotificationMap(frame['stage_timestamps']);
  final pubAt = '${st['broadcast'] ?? st['acknowledged'] ?? frame['created_at'] ?? ctx.now.toIso8601String()}'.trim();
  final pubDt = DateTime.tryParse(pubAt) ?? ctx.now;
  final rawElapsed = ctx.now.difference(pubDt).inSeconds;
  final cat = '${frame['ai_category'] ?? frame['category'] ?? 'other'}'.trim();
  final triage = '${frame['urgency'] ?? frame['ai_suggested_urgency'] ?? 'P3'}'.trim();
  final recMeta = WidgetNotificationRecommendationMeta(
    eventTitle: ctx.title,
    publishedAt: pubAt,
    publishedNoWib: '',
    elapsedSeconds: rawElapsed < 0 ? 0 : rawElapsed,
    elapsedText: '',
    lastProcess: ctx.status,
    category: cat,
    triage: triage,
    aiSuggestedUrgency: frame['ai_suggested_urgency']?.toString(),
    matchPercent: pct,
    isOffered: isOffered,
  );
  return buildSystemNotificationMsg(
    'sys:rec:${ctx.tid}',
    ctx.tid,
    'Recommended\nNama : ${ctx.title}\nProses Terakhir : ${ctx.status}\n$pct%',
    ctx.now,
    ctx.ts,
    recMeta: recMeta,
    tzOff: ctx.tzOff,
  );
}

WidgetNotificationMessage buildPeerVolunteerActionMsg({
  required String id,
  required String tid,
  required String volRef,
  required String volName,
  required String kind,
  required String title,
  String? note,
  String? avatarData,
  String? avatarColor,
  required DateTime at,
  required String ts,
  int queueSeq = 0,
  int? tzOff,
}) {
  final cleanNote = (note ?? '').trim();
  final actionVerb = kind == 'volunteer_accepted' ? 'menerima penawaran' : 'membatalkan';
  final headline = '$volName telah $actionVerb Event $title';
  final body = (kind != 'volunteer_accepted' && cleanNote.isNotEmpty) ? '$headline\nAlasan : $cleanNote' : headline;
  return WidgetNotificationMessage(
    id: id,
    incidentId: tid,
    senderType: WidgetNotificationSenderType.user,
    senderId: volRef,
    senderName: volName,
    senderAvatarData: avatarData,
    senderAvatarColor: avatarColor,
    createdAt: at,
    timestampLabel: ts,
    queueSeq: queueSeq,
    tzOffsetMinutes: tzOff,
    text: body,
    userMeta: WidgetNotificationUserMeta(
      kind: kind,
      actorName: volName,
      eventTitle: title,
      note: cleanNote.isEmpty ? null : cleanNote,
    ),
  );
}
