import 'widget_notification_models.dart';

const List<String> _idFullMonths = [
  'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni',
  'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember',
];

/// Grouped chronological chatbox day section (extracted from Kalceria groupMessages.js).
class WidgetNotificationDaySection {
  final String dayKey;
  final String label;
  final List<WidgetNotificationMessage> messages;

  const WidgetNotificationDaySection({
    required this.dayKey,
    required this.label,
    required this.messages,
  });
}

String _wallDayKey(DateTime wall) =>
    '${wall.year}-${wall.month.toString().padLeft(2, '0')}-${wall.day.toString().padLeft(2, '0')}';

/// Compares notification messages chronologically oldest-first (matching Kalceria thread order).
int compareNotificationChronological(WidgetNotificationMessage a, WidgetNotificationMessage b) {
  final byTime = a.createdAt.compareTo(b.createdAt);
  if (byTime != 0) return byTime;
  final bySeq = a.queueSeq.compareTo(b.queueSeq);
  return bySeq != 0 ? bySeq : a.id.compareTo(b.id);
}

/// Formats day-start divider pill using first message's local wall-clock timestamp without 'WIB'.
String formatChatStartDayLabel(DateTime firstMessageUtc, {DateTime? referenceUtc, int? tzOffsetMinutes}) {
  final msgWall = WidgetNotificationMessage.toDisplayWallClock(firstMessageUtc, tzOffsetMinutes: tzOffsetMinutes);
  final refWall = WidgetNotificationMessage.toDisplayWallClock(
    referenceUtc ?? DateTime.now().toUtc(),
    tzOffsetMinutes: tzOffsetMinutes,
  );
  final todayStart = DateTime.utc(refWall.year, refWall.month, refWall.day);
  final yesterdayStart = todayStart.subtract(const Duration(days: 1));
  final msgStart = DateTime.utc(msgWall.year, msgWall.month, msgWall.day);
  final timeStr = WidgetNotificationMessage.formatLocalTime(firstMessageUtc, tzOffsetMinutes: tzOffsetMinutes);

  if (!msgStart.isBefore(todayStart)) {
    return 'Hari Ini $timeStr';
  }
  if (!msgStart.isBefore(yesterdayStart)) {
    return 'Kemarin $timeStr';
  }
  final monthName = _idFullMonths[(msgWall.month - 1).clamp(0, 11)];
  return '${msgWall.day} $monthName ${msgWall.year} $timeStr';
}

/// Groups one-way notifications chronologically (oldest -> newest bottom) with per-day start headers.
List<WidgetNotificationDaySection> groupWidgetNotificationsByDay(
  List<WidgetNotificationMessage> messages, {
  DateTime? referenceUtc,
  int? tzOffsetMinutes,
}) {
  if (messages.isEmpty) return const <WidgetNotificationDaySection>[];
  final sorted = List<WidgetNotificationMessage>.of(messages)..sort(compareNotificationChronological);
  final sections = <WidgetNotificationDaySection>[];
  String? lastKey;
  List<WidgetNotificationMessage> bucket = <WidgetNotificationMessage>[];
  String currentLabel = '';

  for (final msg in sorted) {
    final effectiveTz = msg.tzOffsetMinutes ?? tzOffsetMinutes;
    final key = _wallDayKey(WidgetNotificationMessage.toDisplayWallClock(msg.createdAt, tzOffsetMinutes: effectiveTz));
    if (key != lastKey) {
      if (bucket.isNotEmpty && lastKey != null) {
        sections.add(WidgetNotificationDaySection(dayKey: lastKey, label: currentLabel, messages: bucket));
      }
      lastKey = key;
      currentLabel = formatChatStartDayLabel(msg.createdAt, referenceUtc: referenceUtc, tzOffsetMinutes: effectiveTz);
      bucket = <WidgetNotificationMessage>[msg];
    } else {
      bucket.add(msg);
    }
  }
  if (bucket.isNotEmpty && lastKey != null) {
    sections.add(WidgetNotificationDaySection(dayKey: lastKey, label: currentLabel, messages: bucket));
  }
  return sections;
}
