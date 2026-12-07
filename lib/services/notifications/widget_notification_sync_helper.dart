import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_error_logger.dart';
import '../config/web_instance_scope.dart';
import 'widget_notification_models.dart';

class WidgetNotificationSyncOutcome {
  final List<WidgetNotificationMessage> merged;
  final bool messagesChanged, ackSyncedVer;
  final String nextVer, nextSeenVer;
  final bool? nextUnread;

  const WidgetNotificationSyncOutcome({
    required this.merged,
    required this.messagesChanged,
    required this.nextVer,
    required this.nextSeenVer,
    required this.nextUnread,
    required this.ackSyncedVer,
  });
}

int compareNotificationNewestFirst(WidgetNotificationMessage a, WidgetNotificationMessage b) {
  final byTime = b.createdAt.compareTo(a.createdAt);
  if (byTime != 0) return byTime;
  final bySeq = b.queueSeq.compareTo(a.queueSeq);
  return bySeq != 0 ? bySeq : b.id.compareTo(a.id);
}

/// Kalceria-inspired pure message merger keeping canonical IDs deduplicated & deterministically sorted.
List<WidgetNotificationMessage> mergeWidgetNotificationMessages({
  required List<WidgetNotificationMessage> existing,
  required List<WidgetNotificationMessage> remote,
  required Set<String> recentRealtimeIds,
  required bool Function(WidgetNotificationMessage) isBlockedOrMuted,
  Map<String, DateTime>? recentArrivedAt,
  int maxMessages = 1000,
}) {
  final byId = <String, WidgetNotificationMessage>{};
  for (final msg in remote) {
    if (msg.text.isNotEmpty && !isBlockedOrMuted(msg)) byId[msg.id] = msg;
  }
  final cutoff = DateTime.now().toUtc().subtract(const Duration(seconds: 60));
  for (final msg in existing) {
    if (byId.containsKey(msg.id) || msg.text.isEmpty || isBlockedOrMuted(msg)) continue;
    final hasNewerOwnStatus = msg.id.startsWith('sys:own:') &&
        remote.any((r) => r.id.startsWith('sys:own:${msg.incidentId}:'));
    if (hasNewerOwnStatus) continue;
    final arrivedAt = recentArrivedAt?[msg.id] ?? msg.createdAt.toUtc();
    if (recentRealtimeIds.contains(msg.id) && arrivedAt.isAfter(cutoff)) byId[msg.id] = msg;
  }
  final merged = byId.values.toList()..sort(compareNotificationNewestFirst);
  return merged.length > maxMessages ? merged.sublist(0, maxMessages) : merged;
}

List<WidgetNotificationMessage> _parseRemoteMessages(List<dynamic> rawList) => [
  for (final e in rawList)
    if (e is Map) WidgetNotificationMessage.fromMap(Map<String, dynamic>.from(e)),
];

WidgetNotificationSyncOutcome _resolveSyncUnreadState({
  required List<WidgetNotificationMessage> merged,
  required Set<String> remoteIds,
  required Set<String> seenIds,
  required Set<String> recentRealtimeIds,
  required String nextVer,
  required String currentSeenVer,
  required bool serverUnread,
  required bool seenTappedDuringFetch,
}) {
  final hasUnseenItem = merged.any((m) => !seenIds.contains(m.id));
  final hasUnseenRealtime = merged.any(
    (m) => !remoteIds.contains(m.id) && recentRealtimeIds.contains(m.id) && !seenIds.contains(m.id),
  );
  final watermarkDiff = merged.isNotEmpty && nextVer.isNotEmpty && nextVer != currentSeenVer;

  if (hasUnseenRealtime) {
    return WidgetNotificationSyncOutcome(
      merged: merged,
      messagesChanged: true,
      nextVer: nextVer,
      nextSeenVer: currentSeenVer,
      nextUnread: true,
      ackSyncedVer: false,
    );
  }
  if ((seenIds.isNotEmpty || seenTappedDuringFetch) && merged.isNotEmpty && !hasUnseenItem) {
    return WidgetNotificationSyncOutcome(
      merged: merged,
      messagesChanged: true,
      nextVer: nextVer,
      nextSeenVer: watermarkDiff ? nextVer : currentSeenVer,
      nextUnread: false,
      ackSyncedVer: watermarkDiff,
    );
  }
  if (currentSeenVer.isNotEmpty && !watermarkDiff && !serverUnread) {
    for (final m in merged) {
      seenIds.add(m.id);
    }
    return WidgetNotificationSyncOutcome(
      merged: merged,
      messagesChanged: true,
      nextVer: nextVer,
      nextSeenVer: currentSeenVer,
      nextUnread: false,
      ackSyncedVer: false,
    );
  }
  final turnOn = merged.isNotEmpty && (watermarkDiff || (serverUnread && hasUnseenItem));
  return WidgetNotificationSyncOutcome(
    merged: merged,
    messagesChanged: true,
    nextVer: nextVer,
    nextSeenVer: currentSeenVer,
    nextUnread: turnOn ? true : null,
    ackSyncedVer: false,
  );
}

bool? _resolveUnchangedUnread({
  required Map<String, dynamic> response,
  required List<WidgetNotificationMessage> currentMessages,
  required Set<String> seenIds,
  required Set<String> recentRealtimeIds,
  required String nextVer,
  required String nextSeenVer,
  required bool seenTappedDuringFetch,
}) {
  final hasUnseenRt = currentMessages.any((m) => recentRealtimeIds.contains(m.id) && !seenIds.contains(m.id));
  if (hasUnseenRt) return null;
  if (nextSeenVer.isNotEmpty && nextSeenVer == nextVer && response['has_unread'] == false) {
    seenIds.addAll(currentMessages.map((m) => m.id));
    return false;
  }
  if (response['has_unread'] == true && nextVer.isNotEmpty && nextVer != nextSeenVer && !seenTappedDuringFetch && currentMessages.isNotEmpty) {
    return true;
  }
  return null;
}

WidgetNotificationSyncOutcome reconcileRemoteNotificationSync({
  required Map<String, dynamic> response,
  required List<WidgetNotificationMessage> currentMessages,
  required Set<String> seenIds,
  required Set<String> recentRealtimeIds,
  required String currentLastVer,
  required String currentSeenVer,
  required bool hasInitialSync,
  required bool Function(WidgetNotificationMessage) isBlockedOrMuted,
  Map<String, DateTime>? recentArrivedAt,
  bool seenTappedDuringFetch = false,
}) {
  final serverVer = '${response['ver'] ?? ''}'.trim();
  final serverSeen = '${response['seen_ver'] ?? ''}'.trim();
  final nextVer = serverVer.isNotEmpty ? serverVer : currentLastVer;
  final nextSeenVer = serverSeen.isNotEmpty ? serverSeen : currentSeenVer;
  final unchanged = response['unchanged'] == true && hasInitialSync;
  if (unchanged || response['messages'] is! List) {
    final unchangedUnread = unchanged
        ? _resolveUnchangedUnread(
            response: response,
            currentMessages: currentMessages,
            seenIds: seenIds,
            recentRealtimeIds: recentRealtimeIds,
            nextVer: nextVer,
            nextSeenVer: nextSeenVer,
            seenTappedDuringFetch: seenTappedDuringFetch,
          )
        : null;
    return WidgetNotificationSyncOutcome(
      merged: List<WidgetNotificationMessage>.of(currentMessages),
      messagesChanged: false,
      nextVer: nextVer,
      nextSeenVer: nextSeenVer,
      nextUnread: unchangedUnread,
      ackSyncedVer: false,
    );
  }
  final remote = _parseRemoteMessages(response['messages'] as List);
  final merged = mergeWidgetNotificationMessages(
    existing: currentMessages,
    remote: remote,
    recentRealtimeIds: recentRealtimeIds,
    isBlockedOrMuted: isBlockedOrMuted,
    recentArrivedAt: recentArrivedAt,
  );
  return _resolveSyncUnreadState(
    merged: merged,
    remoteIds: {for (final r in remote) r.id},
    seenIds: seenIds,
    recentRealtimeIds: recentRealtimeIds,
    nextVer: nextVer,
    currentSeenVer: nextSeenVer,
    serverUnread: response['has_unread'] != false,
    seenTappedDuringFetch: seenTappedDuringFetch,
  );
}

/// Guarded client-side watermark persistence across browser reloads and app relaunches.
class WidgetNotificationSeenPrefs {
  static String _seenKey(String uid) => scopedStorageKey('commencys.widget.seen_ver.${uid.trim()}');

  static Future<String> loadSeenVer(String uid) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return '';
    try { return ((await SharedPreferences.getInstance()).getString(_seenKey(cleanUid)) ?? '').trim(); }
    on MissingPluginException { return ''; } on Exception catch (err) { recordHandledError('NotifSeen.load', err); return ''; }
  }

  static Future<void> saveSeenVer(String uid, String ver) async {
    final cleanUid = uid.trim(), cleanVer = ver.trim();
    if (cleanUid.isEmpty || cleanVer.isEmpty) return;
    try { await (await SharedPreferences.getInstance()).setString(_seenKey(cleanUid), cleanVer); }
    on MissingPluginException { /* Ignored in headless tests. */ } on Exception catch (err) { recordHandledError('NotifSeen.save', err); }
  }
}
