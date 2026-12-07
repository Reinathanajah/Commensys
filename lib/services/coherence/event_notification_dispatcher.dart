import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../../theme/app_tokens.dart';
import '../auth_session_service.dart';
import '../websocket_service.dart';
import 'in_app_event_banner_helper.dart';

export 'in_app_event_banner_helper.dart';

/// Shared live toggle for incoming user-targeted Event notifications.
class AppNotificationPreferences {
  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(true);
}

const Set<String> _notifiableEventTypes = {
  'incident.created', 'incident.broadcast', 'incident.ai_updated', 'incident.offered',
  'incident.corrected', 'incident.sos', 'incident.accepted', 'incident.resolved', 'incident.cancelled',
};

const Set<String> _selfNotifiableEventTypes = {
  'incident.accepted',
  'incident.resolved',
  'incident.cancelled',
};

String _trimmedField(dynamic raw) => raw == null ? '' : raw.toString().trim();

bool _containsUserId(dynamic raw, String uid) => raw is List && raw.any((e) => e.toString().trim() == uid);

bool _isSelfReporterFrameNotifiable(String type, Map<String, dynamic> frame, String uid) {
  if (!_selfNotifiableEventTypes.contains(type)) return false;
  if (type != 'incident.accepted') return true;
  final acceptedBy = _trimmedField(frame['accepted_by']);
  final accepted = frame['accepted_volunteer_ids'] ?? frame['accepted_volunteers'];
  return acceptedBy != uid && !_containsUserId(accepted, uid);
}

bool _isPeerFrameTargetingUser(Map<String, dynamic> frame, String uid) {
  if (_trimmedField(frame['offered_to']) == uid || _trimmedField(frame['accepted_by']) == uid) return true;
  if (_containsUserId(frame['offered_to_list'] ?? frame['offered_volunteers'], uid)) return true;
  if (_containsUserId(frame['accepted_volunteer_ids'] ?? frame['accepted_volunteers'], uid)) return true;
  if (_containsUserId(frame['revoked_volunteer_ids'], uid) || frame['recommended'] == true) return true;
  return _trimmedField(frame['notification_title']).isNotEmpty || _trimmedField(frame['notification_caption']).isNotEmpty;
}

/// Returns true only when [frame] targets [session] or reports responder progress on their ticket.
bool isEventTargetedToUser(Map<String, dynamic> frame, AuthSession? session, {bool isOwnIncident = false}) {
  final type = _trimmedField(frame['type']);
  if (!_notifiableEventTypes.contains(type) || session == null) return false;
  final uid = session.userId.trim();
  if (uid.isEmpty) return false;
  final reporterRef = _trimmedField(frame['reporter_ref']);
  final isSelfReporter = isOwnIncident || (reporterRef.isNotEmpty && reporterRef == uid);
  return isSelfReporter
      ? _isSelfReporterFrameNotifiable(type, frame, uid)
      : _isPeerFrameTargetingUser(frame, uid);
}

/// Listens to [CoordinationSocket] and shows the in-app banner ONLY for cancel/resolve events.
class AppEventNotificationListener {
  final ListQueue<String> _recentKeys = ListQueue<String>();
  StreamSubscription<Map<String, dynamic>>? _sub;

  bool _markSeen(String key) {
    if (_recentKeys.contains(key)) return false;
    _recentKeys.addLast(key);
    if (_recentKeys.length > 80) _recentKeys.removeFirst();
    return true;
  }

  void attach({
    required CoordinationSocket socket,
    required AuthSessionService authSession,
    required void Function(InAppEventBannerPayload payload) onNotify,
    bool Function(String ticketId)? isOwnIncident,
    Incident? Function(String ticketId)? lookupIncident,
  }) {
    _sub?.cancel();
    _sub = socket.messages.listen((frame) {
      if (!AppNotificationPreferences.enabled.value) return;
      final ticketId = (frame['id'] ?? frame['incident_id'] ?? '').toString().trim();
      final own = ticketId.isNotEmpty && (isOwnIncident?.call(ticketId) ?? false);
      final cached = ticketId.isNotEmpty ? lookupIncident?.call(ticketId) : null;
      final payload = buildTerminalBannerPayloadFromFrame(frame, authSession.currentSession, isOwnIncident: own, cachedIncident: cached);
      if (payload != null && _markSeen(payload.dedupKey)) onNotify(payload);
    });
  }

  /// Emits an immediate deduplicated in-app banner when the user cancels or resolves an event locally.
  void dispatchLocal(InAppEventBannerPayload payload, {required void Function(InAppEventBannerPayload payload) onNotify}) {
    if (!AppNotificationPreferences.enabled.value || !_markSeen(payload.dedupKey)) return;
    onNotify(payload);
  }

  void showBanner(BuildContext context, InAppEventBannerPayload payload, {void Function(InAppEventBannerPayload payload)? onViewResolved}) {
    if (!AppNotificationPreferences.enabled.value) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        key: const Key('app_event_notification_snackbar'),
        elevation: 0,
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppTokens.navyCanvasMid,
        content: buildTerminalBannerContent(payload),
        action: (!payload.isCancelled && onViewResolved != null)
            ? SnackBarAction(key: const Key('app_event_notification_lihat_btn'), label: 'Lihat', textColor: Colors.white, onPressed: () => onViewResolved(payload))
            : null,
      ),
    );
  }

  void dispose() { _sub?.cancel(); _sub = null; }
}
