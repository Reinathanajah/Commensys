import '../auth_session_service.dart';
import 'widget_notification_meta.dart';
import 'widget_notification_realtime_mapper.dart';

export 'widget_notification_meta.dart';

enum WidgetNotificationSenderType { system, user }

const String kCommensysSystemAvatarAsset = 'assets/images/Logo_Gambar_crop.png';
final RegExp _trailingWibRe = RegExp(r'\s*WIB$', caseSensitive: false);

/// Built-in one-way notification message sent strictly by System or another User.
class WidgetNotificationMessage {
  final String id, incidentId, senderId, senderName, text, timestampLabel;
  final WidgetNotificationSenderType senderType;
  final String? senderAvatarAsset, senderAvatarData, senderAvatarColor;
  final DateTime createdAt;
  final WidgetNotificationAdminMeta? adminMeta;
  final WidgetNotificationRecommendationMeta? recMeta;
  final WidgetNotificationUserMeta? userMeta;
  final WidgetNotificationReportMeta? reportMeta;
  final int queueSeq;
  final int? tzOffsetMinutes;

  const WidgetNotificationMessage({
    required this.id,
    required this.incidentId,
    required this.senderType,
    required this.senderId,
    required this.senderName,
    this.senderAvatarAsset,
    this.senderAvatarData,
    this.senderAvatarColor,
    required this.text,
    required this.createdAt,
    required this.timestampLabel,
    this.adminMeta,
    this.recMeta,
    this.userMeta,
    this.reportMeta,
    this.queueSeq = 0,
    this.tzOffsetMinutes,
  });

  static DateTime toDisplayWallClock(DateTime dt, {int? tzOffsetMinutes}) {
    if (tzOffsetMinutes != null) {
      return dt.toUtc().add(Duration(minutes: tzOffsetMinutes.clamp(-720, 840)));
    }
    return dt.toLocal();
  }

  static String formatLocalTime(DateTime dt, {int? tzOffsetMinutes}) {
    final wall = toDisplayWallClock(dt, tzOffsetMinutes: tzOffsetMinutes);
    return '${wall.hour.toString().padLeft(2, '0')}:${wall.minute.toString().padLeft(2, '0')}';
  }

  static String formatWibTime(DateTime dt, {int? tzOffsetMinutes}) =>
      formatLocalTime(dt, tzOffsetMinutes: tzOffsetMinutes);

  static int? _parseOptInt(dynamic raw) => raw is num ? raw.toInt() : int.tryParse('$raw');

  static T? _parseNestedMeta<T>(dynamic raw, T Function(Map<String, dynamic>) builder) =>
      raw is Map ? builder(Map<String, dynamic>.from(raw)) : null;

  static String _resolveTimestampLabel(Map<String, dynamic> map, DateTime parsedAt, String rawAt, int? tzOff) {
    if (tzOff != null && rawAt.isNotEmpty) {
      return formatLocalTime(parsedAt, tzOffsetMinutes: tzOff);
    }
    final rawTs = '${map['timestamp_local'] ?? map['timestamp_wib'] ?? ''}'.replaceFirst(_trailingWibRe, '').trim();
    return rawTs.isNotEmpty ? rawTs : formatLocalTime(parsedAt, tzOffsetMinutes: tzOff);
  }

  factory WidgetNotificationMessage.fromMap(Map<String, dynamic> map) {
    final isSystem = '${map['sender_type'] ?? 'system'}'.trim().toLowerCase() != 'user';
    final rawAt = '${map['created_at'] ?? ''}'.trim();
    final parsedAt = DateTime.tryParse(rawAt) ?? DateTime.now();
    final tzOff = _parseOptInt(map['tz_offset_minutes']);
    final seq = _parseOptInt(map['queue_seq']) ?? 0;
    return WidgetNotificationMessage(
      id: '${map['id'] ?? 'msg_${parsedAt.millisecondsSinceEpoch}'}',
      incidentId: '${map['incident_id'] ?? ''}',
      senderType: isSystem ? WidgetNotificationSenderType.system : WidgetNotificationSenderType.user,
      senderId: '${map['sender_id'] ?? (isSystem ? 'system:commensys' : 'user:peer')}',
      senderName: '${map['sender_name'] ?? (isSystem ? 'Commensys System' : 'Warga Commensys')}',
      senderAvatarAsset: isSystem ? ('${map['sender_avatar_asset'] ?? kCommensysSystemAvatarAsset}') : null,
      senderAvatarData: map['sender_avatar_data']?.toString(),
      senderAvatarColor: map['sender_avatar_color']?.toString(),
      text: '${map['text'] ?? ''}'.trim(),
      createdAt: parsedAt,
      timestampLabel: _resolveTimestampLabel(map, parsedAt, rawAt, tzOff),
      adminMeta: _parseNestedMeta(map['admin_meta'], WidgetNotificationAdminMeta.fromMap),
      recMeta: _parseNestedMeta(map['rec_meta'], WidgetNotificationRecommendationMeta.fromMap),
      userMeta: _parseNestedMeta(map['user_meta'], WidgetNotificationUserMeta.fromMap),
      reportMeta: _parseNestedMeta(map['report_meta'], WidgetNotificationReportMeta.fromMap),
      queueSeq: seq < 0 ? 0 : seq,
      tzOffsetMinutes: tzOff,
    );
  }

  /// Translates a live WebSocket lifecycle frame into a canonical System or Peer User chatbox item.
  static WidgetNotificationMessage? fromRealtimeFrame(Map<String, dynamic> frame, AuthSession? session) =>
      translateRealtimeFrameToNotification(frame, session);
}
