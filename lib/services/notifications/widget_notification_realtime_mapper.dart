import '../auth_session_service.dart';
import 'widget_notification_models.dart';
import 'widget_notification_realtime_builders.dart';

const Set<String> _directPushTypes = {
  'moderation.notification',
  'admin.notification',
  'system.notification',
  'account.deleted',
};

const Set<String> _communityBroadcastTypes = {
  'incident.created',
  'incident.broadcast',
  'incident.sos',
};

const Set<String> _volunteerTerminalTypes = {
  'incident.resolved',
  'incident.cancelled',
  'incident.purged',
  'incident.status_adjusted',
};

const Set<String> _ownLifecycleTypes = {
  'incident.created',
  'incident.sos',
  'incident.broadcast',
  'incident.resolved',
  'incident.cancelled',
  'incident.purged',
};

WidgetNotificationMessage? _translateDirectPushFrame(Map<String, dynamic> frame, String type, String uid) {
  final tgt = trimNotificationField(frame['target_user_id'] ?? (type == 'account.deleted' ? frame['user_id'] : null));
  if (uid.isNotEmpty && tgt.isNotEmpty && tgt != uid) return null;
  if (type == 'account.deleted' && (uid.isEmpty || tgt.isEmpty || tgt != uid)) return null;
  if (frame['notification'] is Map) {
    return WidgetNotificationMessage.fromMap(asNotificationMap(frame['notification']));
  }
  if (type == 'moderation.notification') return null;
  final fallbackText = type == 'account.deleted' ? 'Akun Anda telah dihapus oleh Admin.' : '';
  final text = '${frame['text'] ?? frame['message'] ?? fallbackText}'.trim();
  if (text.isEmpty) return null;
  final now = DateTime.tryParse('${frame['created_at'] ?? ''}') ?? DateTime.now();
  final tzOff = parseNotificationInt(frame['tz_offset_minutes']);
  final ts = WidgetNotificationMessage.formatLocalTime(now, tzOffsetMinutes: tzOff);
  final id = '${frame['id'] ?? (type == 'account.deleted' ? 'sys:account_deleted:$uid:${now.millisecondsSinceEpoch}' : 'sys:push:${now.millisecondsSinceEpoch}')}'.trim();
  return buildSystemNotificationMsg(id, trimNotificationField(frame['incident_id']), text, now, ts, tzOff: tzOff);
}

WidgetNotificationMessage? _translateVolunteerMapNotification(Map<String, dynamic> frame, IncidentRealtimeFrameCtx ctx) {
  final vn = asNotificationMap(frame['volunteer_notification']);
  final volRef = trimNotificationField(vn['volunteer_ref']);
  if (volRef.isEmpty) return null;
  final kind = '${vn['kind'] ?? 'volunteer_accepted'}'.trim();
  final evTitle = '${vn['title'] ?? ctx.title}'.trim();
  final at = DateTime.tryParse('${vn['at'] ?? ''}') ?? ctx.now;
  final atTs = WidgetNotificationMessage.formatLocalTime(at, tzOffsetMinutes: ctx.tzOff);
  final vnSeq = parseNotificationInt(vn['queue_seq'] ?? frame['queue_seq']) ?? ctx.topSeq;
  if (volRef == ctx.uid) {
    final selfText = kind == 'volunteer_accepted'
        ? 'Anda bergabung sebagai relawan pada Event $evTitle.'
        : 'Anda keluar dari Event $evTitle.';
    return buildSystemNotificationMsg(
      'sys:self_vol:${ctx.tid}:${ctx.uid}:$kind:${at.millisecondsSinceEpoch ~/ 1000}',
      ctx.tid, selfText, at, atTs, seq: vnSeq, tzOff: ctx.tzOff,
    );
  }
  if (!ctx.isParticipant) return null;
  return buildPeerVolunteerActionMsg(
    id: '${vn['id'] ?? 'usr:accept:${ctx.tid}:$volRef:1'}',
    tid: ctx.tid, volRef: volRef, volName: '${vn['volunteer_name'] ?? 'Relawan Commensys'}'.trim(),
    kind: kind, title: evTitle, note: vn['note']?.toString(),
    avatarData: vn['volunteer_avatar_data']?.toString(), avatarColor: vn['volunteer_avatar_color']?.toString(),
    at: at, ts: atTs, queueSeq: vnSeq, tzOff: ctx.tzOff,
  );
}

WidgetNotificationMessage? _translateAcceptedActor(Map<String, dynamic> frame, IncidentRealtimeFrameCtx ctx, String accRef) {
  if (accRef == ctx.uid) {
    return buildSystemNotificationMsg(
      'sys:self_vol:${ctx.tid}:${ctx.uid}:volunteer_accepted:${ctx.now.millisecondsSinceEpoch ~/ 1000}',
      ctx.tid, 'Anda bergabung sebagai relawan pada Event ${ctx.title}.', ctx.now, ctx.ts, seq: ctx.topSeq, tzOff: ctx.tzOff,
    );
  }
  if (!ctx.isParticipant) return null;
  return buildPeerVolunteerActionMsg(
    id: 'usr:accept:${ctx.tid}:$accRef:1', tid: ctx.tid, volRef: accRef, kind: 'volunteer_accepted', title: ctx.title,
    volName: '${frame['accepted_actor_name'] ?? frame['responder_name'] ?? 'Relawan Commensys'}'.trim(),
    avatarData: (frame['accepted_actor_avatar_data'] ?? frame['responder_avatar_data'])?.toString(),
    avatarColor: (frame['accepted_actor_avatar_color'] ?? frame['responder_avatar_color'])?.toString(),
    at: ctx.now, ts: ctx.ts, queueSeq: ctx.topSeq, tzOff: ctx.tzOff,
  );
}

WidgetNotificationMessage? _translateAbandonedActor(Map<String, dynamic> frame, IncidentRealtimeFrameCtx ctx, String abRef) {
  if (abRef == ctx.uid) {
    return buildSystemNotificationMsg(
      'sys:self_vol:${ctx.tid}:${ctx.uid}:volunteer_abandoned:${ctx.now.millisecondsSinceEpoch ~/ 1000}',
      ctx.tid, 'Anda keluar dari Event ${ctx.title}.', ctx.now, ctx.ts, seq: ctx.topSeq, tzOff: ctx.tzOff,
    );
  }
  if (!ctx.isParticipant) return null;
  return buildPeerVolunteerActionMsg(
    id: 'usr:aband:${ctx.tid}:$abRef:${ctx.now.millisecondsSinceEpoch ~/ 1000}',
    tid: ctx.tid, volRef: abRef, kind: 'volunteer_abandoned', title: ctx.title,
    volName: '${frame['abandoned_name'] ?? 'Relawan Commensys'}'.trim(), note: frame['abandoned_note']?.toString(),
    avatarData: frame['abandoned_avatar_data']?.toString(), avatarColor: frame['abandoned_avatar_color']?.toString(),
    at: ctx.now, ts: ctx.ts, queueSeq: ctx.topSeq, tzOff: ctx.tzOff,
  );
}

(bool handled, WidgetNotificationMessage? msg) _tryTranslateVolunteerAction(
  Map<String, dynamic> frame,
  IncidentRealtimeFrameCtx ctx,
) {
  if (frame['volunteer_notification'] is Map) {
    return (true, _translateVolunteerMapNotification(frame, ctx));
  }
  final accRef = trimNotificationField(frame['accepted_actor_ref'] ?? frame['accepted_by']);
  if ((ctx.type == 'incident.assignment_accepted' || ctx.type == 'incident.accepted') && accRef.isNotEmpty) {
    return (true, _translateAcceptedActor(frame, ctx, accRef));
  }
  final abRef = trimNotificationField(frame['abandoned_by']);
  if (ctx.type == 'incident.assignment_abandoned' && abRef.isNotEmpty) {
    return (true, _translateAbandonedActor(frame, ctx, abRef));
  }
  return (false, null);
}

WidgetNotificationMessage? _translateParticipantProgress(Map<String, dynamic> frame, IncidentRealtimeFrameCtx ctx) {
  if (!ctx.isParticipant) return null;
  if (frame['admin_notification'] is Map) {
    final adminMap = asNotificationMap(frame['admin_notification']);
    final meta = WidgetNotificationAdminMeta.fromMap(adminMap);
    final adminSeq = parseNotificationInt(adminMap['queue_seq'] ?? frame['queue_seq']) ?? ctx.topSeq;
    return buildSystemNotificationMsg(
      '${adminMap['id'] ?? 'sys:${meta.kind}:${ctx.tid}'}',
      ctx.tid, '${meta.buildLeadText()}\nAlasan : ${meta.reason}', ctx.now, ctx.ts,
      meta: meta, seq: adminSeq, tzOff: ctx.tzOff,
    );
  }
  final epochSec = ctx.now.millisecondsSinceEpoch ~/ 1000;
  if (ctx.type == 'incident.ai_updated') {
    final urg = '${frame['urgency'] ?? frame['ai_suggested_urgency'] ?? 'P3'}'.trim();
    return buildSystemNotificationMsg('sys:ai:${ctx.tid}:$urg', ctx.tid, 'Laya AI menyelesaikan triase Event ${ctx.title} ($urg).', ctx.now, ctx.ts, seq: ctx.topSeq, tzOff: ctx.tzOff);
  }
  if (ctx.type == 'incident.responder_arrived') {
    return null;
  }
  if (ctx.type == 'incident.corrected' || ctx.type == 'incident.updated') {
    return buildSystemNotificationMsg('sys:upd:${ctx.tid}:$epochSec', ctx.tid, 'Detail Event ${ctx.title} telah diperbarui.', ctx.now, ctx.ts, seq: ctx.topSeq, tzOff: ctx.tzOff);
  }
  return null;
}

WidgetNotificationMessage _translatePeerBroadcast(Map<String, dynamic> frame, IncidentRealtimeFrameCtx ctx) {
  if (frame['recommended'] == true) {
    return buildRecommendationSystemMsg(frame, ctx, isOffered: false);
  }
  final reporterName = '${frame['reporter_name'] ?? 'Warga Commensys'}'.trim();
  final cat = '${frame['category'] ?? 'kejadian'}'.trim().toUpperCase();
  return WidgetNotificationMessage(
    id: 'usr:bcast:${ctx.tid}', incidentId: ctx.tid, senderType: WidgetNotificationSenderType.user,
    senderId: ctx.reporterRef, senderName: reporterName,
    senderAvatarData: frame['reporter_avatar_data']?.toString(), senderAvatarColor: frame['reporter_avatar_color']?.toString(),
    text: '$reporterName menyiarkan laporan [$cat]: ${ctx.title}', createdAt: ctx.now, timestampLabel: ctx.ts, tzOffsetMinutes: ctx.tzOff,
  );
}

WidgetNotificationMessage? _translateOfferFrame(Map<String, dynamic> frame, IncidentRealtimeFrameCtx ctx) {
  final offeredList = parseNotificationIdSet(frame['offered_volunteers']);
  if (ctx.uid.isNotEmpty && trimNotificationField(frame['offered_to']) != ctx.uid && !offeredList.contains(ctx.uid)) {
    return null;
  }
  return buildRecommendationSystemMsg(frame, ctx, isOffered: true);
}

String _resolveTerminalOutcome(String type, String status) {
  if (status == 'resolved' || type == 'incident.resolved') return 'resolved';
  if (status == 'cancelled' || type == 'incident.cancelled' || type == 'incident.purged') return 'cancelled';
  return '';
}

WidgetNotificationMessage? _translateVolunteerTerminalOutcome(Map<String, dynamic> frame, IncidentRealtimeFrameCtx ctx) {
  final outcome = _resolveTerminalOutcome(ctx.type, ctx.status);
  if (outcome.isEmpty || ctx.uid.isEmpty) return null;
  final revoked = parseNotificationIdSet(frame['revoked_volunteer_ids']);
  final acceptedBy = trimNotificationField(frame['accepted_by']);
  if (!revoked.contains(ctx.uid) && !ctx.acceptedSet.contains(ctx.uid) && acceptedBy != ctx.uid) {
    return null;
  }
  final vSeqRaw = frame['volunteer_queue_seqs'] is Map ? (frame['volunteer_queue_seqs'] as Map)[ctx.uid] : null;
  final vText = outcome == 'resolved'
      ? 'Event ${ctx.title} yang Anda ambil dianggap telah selesai.'
      : 'Event ${ctx.title} yang Anda ambil telah dibatalkan.';
  return buildSystemNotificationMsg(
    'sys:vol_event:${ctx.tid}:${ctx.uid}:$outcome', ctx.tid, vText, ctx.now, ctx.ts,
    seq: parseNotificationInt(vSeqRaw) ?? ctx.topSeq, tzOff: ctx.tzOff,
  );
}

WidgetNotificationMessage? _translateBroadcastOrLifecycle(Map<String, dynamic> frame, IncidentRealtimeFrameCtx ctx) {
  if (_communityBroadcastTypes.contains(ctx.type) && ctx.reporterRef.isNotEmpty && ctx.reporterRef != ctx.uid) {
    return _translatePeerBroadcast(frame, ctx);
  }
  if (ctx.type == 'incident.offered') return _translateOfferFrame(frame, ctx);
  if (!ctx.isOwnReport && _volunteerTerminalTypes.contains(ctx.type)) {
    return _translateVolunteerTerminalOutcome(frame, ctx);
  }
  if (!ctx.isOwnReport || !_ownLifecycleTypes.contains(ctx.type)) return null;
  final sysText = switch (ctx.type) {
    'incident.resolved' => 'Laporan Anda (${ctx.title}) telah diselesaikan.',
    'incident.cancelled' || 'incident.purged' => 'Laporan Anda (${ctx.title}) telah dibatalkan.',
    _ => 'Sistem menyiarkan laporan Anda (${ctx.title}) ke komunitas sekitar.',
  };
  return buildSystemNotificationMsg('sys:own:${ctx.tid}:${ctx.status}', ctx.tid, sysText, ctx.now, ctx.ts, seq: ctx.topSeq, tzOff: ctx.tzOff);
}

/// Translates live WebSocket lifecycle & moderation frames into canonical System or Peer User chatbox messages.
WidgetNotificationMessage? translateRealtimeFrameToNotification(Map<String, dynamic> frame, AuthSession? session) {
  final type = trimNotificationField(frame['type']);
  final uid = session?.userId.trim() ?? '';
  if (type.startsWith('call.')) return null;
  if (_directPushTypes.contains(type)) return _translateDirectPushFrame(frame, type, uid);

  final tid = trimNotificationField(frame['id'] ?? frame['incident_id']);
  if (!type.startsWith('incident.') || tid.isEmpty) return null;

  final ctx = buildIncidentFrameCtx(frame, type, uid, tid);
  final volunteerResult = _tryTranslateVolunteerAction(frame, ctx);
  if (volunteerResult.$1) return volunteerResult.$2;

  final progress = _translateParticipantProgress(frame, ctx);
  if (progress != null) return progress;
  return _translateBroadcastOrLifecycle(frame, ctx);
}
