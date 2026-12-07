import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/api_http_exception.dart';
import '../api_client.dart';
import '../app_error_logger.dart';
import '../auth_session_service.dart';
import '../relations/user_relations_controller.dart';
import '../websocket_service.dart';
import 'envelope_notification_formatter.dart';
import 'home_widget_platform_bridge.dart';
import 'widget_notification_bindings.dart';
import 'widget_notification_models.dart';
import 'widget_notification_sync_helper.dart';

/// Real-time one-way notification inbox controller combining Kalceria O(1) watermark sync & WS push.
class WidgetNotificationController extends ChangeNotifier {
  final ApiClient? api;
  final AuthSessionService? authSession;
  final UserRelationsController? relations;
  final Duration syncInterval;
  final List<WidgetNotificationMessage> _messages = <WidgetNotificationMessage>[];
  final List<WidgetNotificationMessage> _osTrayMessages = <WidgetNotificationMessage>[];
  final Set<String> _seenIds = <String>{}, _recentRealtimeIds = <String>{}, _dispatchedOsIds = <String>{};
  final Map<String, DateTime> _recentArrivedAt = <String, DateTime>{};
  final WidgetNotificationBindings _bindings = WidgetNotificationBindings();

  String _lastVer = '', _seenVer = '', _activeUid = '';
  bool _hasUnreadDot, _isLoading = false, _isSyncing = false, _resyncQueued = false, _disposed = false, _hasInitialSync = false, _preserveDeletionNoticeOnce = false;
  int _stateEpoch = 0, _seenAckEpoch = 0;
  String? _errorMessage;
  WidgetNotificationMessage? _activeBannerMessage;
  VoidCallback? onOpenEnvelopeRequested;

  WidgetNotificationController({
    this.api, this.authSession, this.relations, this.syncInterval = const Duration(seconds: 6),
    List<WidgetNotificationMessage> initialMessages = const [], bool initialHasUnreadDot = false,
  }) : _hasUnreadDot = initialHasUnreadDot {
    _activeUid = authSession?.currentSession?.userId.trim() ?? '';
    for (final msg in initialMessages) {
      _messages.add(msg);
      _dispatchedOsIds.add(msg.id);
      if (!initialHasUnreadDot) _seenIds.add(msg.id);
    }
    _messages.sort(compareNotificationNewestFirst);
  }

  List<WidgetNotificationMessage> get messages => List<WidgetNotificationMessage>.unmodifiable(_messages);
  List<WidgetNotificationMessage> get osTrayMessages => List<WidgetNotificationMessage>.unmodifiable(_osTrayMessages);
  bool get hasUnreadDot => _hasUnreadDot;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  String get watermarkVersion => _lastVer;
  WidgetNotificationMessage? get activeBannerMessage => _activeBannerMessage;

  void attachRealtime({CoordinationSocket? socket, bool enablePolling = true}) {
    HomeWidgetPlatformBridge.primeEnvelopeNotifications();
    _bindings.attach(
      socket: socket, authSession: authSession, relations: relations,
      pollInterval: (enablePolling && api != null) ? syncInterval : null,
      onFrame: _onRealtimeFrame, onReconnect: () => unawaited(syncFromBackend(silent: true)),
      onAuthChanged: _onAuthSessionChanged, onRelationsChanged: _onRelationsChanged,
      onPollTick: () => unawaited(syncFromBackend(silent: true)),
    );
  }

  void _onRelationsChanged() {
    _messages.removeWhere(_isSenderMutedOrBlocked);
    _osTrayMessages.removeWhere(_isSenderMutedOrBlocked);
    if (_activeBannerMessage != null && _isSenderMutedOrBlocked(_activeBannerMessage!)) {
      _activeBannerMessage = null;
    }
    if (!_disposed) notifyListeners();
  }

  void _onAuthSessionChanged() {
    final nextUid = authSession?.currentSession?.userId.trim() ?? '';
    if (nextUid == _activeUid) return;
    _activeUid = nextUid;
    _stateEpoch++; _seenAckEpoch = 0; _resyncQueued = false;
    final keepDeletion = nextUid.isEmpty && _preserveDeletionNoticeOnce;
    _preserveDeletionNoticeOnce = false;
    if (keepDeletion) {
      final kept = _messages.where((m) => m.id.startsWith('sys:account_deleted:')).toList();
      _messages..clear()..addAll(kept);
      _osTrayMessages..clear()..addAll(kept);
      _activeBannerMessage = kept.isNotEmpty ? kept.first : null;
      _seenIds.clear(); _recentRealtimeIds.clear(); _recentArrivedAt.clear(); _dispatchedOsIds.clear();
      _lastVer = ''; _seenVer = ''; _hasInitialSync = false;
      notifyListeners();
      return;
    }
    _messages.clear(); _osTrayMessages.clear(); _seenIds.clear(); _recentRealtimeIds.clear(); _recentArrivedAt.clear(); _dispatchedOsIds.clear();
    _activeBannerMessage = null;
    _lastVer = ''; _seenVer = ''; _hasInitialSync = false; _setUnreadDot(false);
    unawaited(HomeWidgetPlatformBridge.cancelEnvelopeNotification());
    notifyListeners();
    if (nextUid.isNotEmpty) unawaited(syncFromBackend(silent: true));
  }

  void handleAppResumed() => unawaited(syncFromBackend(silent: true));

  void handleAccountDeletedFrame(Map<String, dynamic> frame) {
    if (_disposed) return;
    final uid = (authSession?.currentSession?.userId ?? '').trim().isNotEmpty ? authSession!.currentSession!.userId.trim() : _activeUid;
    final tgt = '${frame['target_user_id'] ?? frame['user_id'] ?? ''}'.trim();
    if (uid.isEmpty || tgt.isEmpty || tgt != uid) return;
    final text = '${frame['message'] ?? frame['text'] ?? 'Akun Anda telah dihapus oleh Admin.'}'.trim();
    if (text.isEmpty) return;
    final now = DateTime.now();
    _preserveDeletionNoticeOnce = true;
    ingestMessage(WidgetNotificationMessage(
      id: 'sys:account_deleted:$uid:${now.millisecondsSinceEpoch}', incidentId: '',
      senderType: WidgetNotificationSenderType.system, senderId: 'system', senderName: 'Commensys System',
      text: text, createdAt: now, timestampLabel: WidgetNotificationMessage.formatLocalTime(now),
    ));
  }

  void _onRealtimeFrame(Map<String, dynamic> frame) {
    if (_disposed) return;
    if ('${frame['type'] ?? ''}'.trim() == 'account.deleted') {
      handleAccountDeletedFrame(frame);
      return;
    }
    final msg = WidgetNotificationMessage.fromRealtimeFrame(frame, authSession?.currentSession);
    if (msg != null && msg.text.isNotEmpty && !_isSenderMutedOrBlocked(msg)) ingestMessage(msg);
  }

  bool _isSenderMutedOrBlocked(WidgetNotificationMessage msg) =>
      msg.senderType == WidgetNotificationSenderType.user && relations != null &&
      (relations!.isMuted(msg.senderId) || relations!.isCallBlockedWith(msg.senderId));

  void _setUnreadDot(bool unread) {
    if (_hasUnreadDot == unread) return;
    _hasUnreadDot = unread;
    unawaited(HomeWidgetPlatformBridge.syncUnreadDot(unread));
  }

  void _dispatchEnvelopeBarAlert(WidgetNotificationMessage msg) {
    if (_disposed || _dispatchedOsIds.contains(msg.id)) return;
    _dispatchedOsIds.add(msg.id);
    _osTrayMessages
      ..removeWhere((m) => m.id == msg.id)
      ..insert(0, msg);
    if (_osTrayMessages.length > 50) _osTrayMessages.removeRange(50, _osTrayMessages.length);
    _activeBannerMessage = msg;
    final summary = summarizeEnvelopeNotification(msg);
    unawaited(HomeWidgetPlatformBridge.showEnvelopeNotification(
      title: summary.title,
      body: summary.osNotificationBody,
      category: summary.categoryLabel,
      onOpenEnvelope: onOpenEnvelopeRequested,
    ));
  }

  void dismissBanner() {
    if (_activeBannerMessage == null) return;
    _activeBannerMessage = null;
    if (!_disposed) notifyListeners();
  }

  void clearOsTray() {
    if (_osTrayMessages.isEmpty && _activeBannerMessage == null) return;
    _osTrayMessages.clear();
    _activeBannerMessage = null;
    unawaited(HomeWidgetPlatformBridge.cancelEnvelopeNotification());
    if (!_disposed) notifyListeners();
  }

  void ingestMessage(WidgetNotificationMessage msg, {bool triggerUnreadDot = true}) {
    if (_disposed) return;
    _stateEpoch++;
    _recentRealtimeIds.add(msg.id);
    _recentArrivedAt[msg.id] = DateTime.now().toUtc();
    _messages..removeWhere((m) => m.id == msg.id)..add(msg)..sort(compareNotificationNewestFirst);
    if (triggerUnreadDot && !_seenIds.contains(msg.id)) {
      _setUnreadDot(true);
      _dispatchEnvelopeBarAlert(msg);
    }
    notifyListeners();
  }

  String _resolveSyncUid(AuthSession? session) {
    final sessionUid = session?.userId.trim() ?? '';
    return sessionUid.isNotEmpty ? sessionUid : _activeUid;
  }

  void _updateOsTrayAfterSync({
    required bool wasInitialSyncDone,
    required Set<String> prevIds,
    required bool hasUnread,
  }) {
    if (!wasInitialSyncDone) {
      for (final m in _messages) {
        _dispatchedOsIds.add(m.id);
      }
      if (hasUnread && _osTrayMessages.isEmpty) {
        _osTrayMessages.addAll(_messages.where((m) => !_seenIds.contains(m.id)).take(5));
      }
      return;
    }
    if (!hasUnread) return;
    final fresh = _messages.where(
      (m) => !prevIds.contains(m.id) && !_seenIds.contains(m.id) && !_dispatchedOsIds.contains(m.id),
    );
    if (fresh.isNotEmpty) _dispatchEnvelopeBarAlert(fresh.first);
  }

  void _applySyncOutcome({
    required WidgetNotificationSyncOutcome out,
    required String reqUid,
    required String auth,
    required bool wasInitialSyncDone,
    required Set<String> prevIds,
  }) {
    _lastVer = out.nextVer;
    if (out.nextSeenVer != _seenVer && reqUid.isNotEmpty) {
      unawaited(WidgetNotificationSeenPrefs.saveSeenVer(reqUid, out.nextSeenVer));
    }
    _seenVer = out.nextSeenVer;
    if (out.messagesChanged) {
      _messages
        ..clear()
        ..addAll(out.merged);
    }
    if (out.ackSyncedVer) {
      unawaited(api!.markNotificationsSeen(authorizationHeader: auth, ver: _seenVer).catchError((_) => <String, dynamic>{}));
    }
    if (out.nextUnread != null) _setUnreadDot(out.nextUnread!);
    _updateOsTrayAfterSync(
      wasInitialSyncDone: wasInitialSyncDone,
      prevIds: prevIds,
      hasUnread: out.nextUnread == true,
    );
    _hasInitialSync = true;
    _errorMessage = null;
  }

  void _recordSyncError(Object err, {required bool silent}) {
    recordHandledError('WidgetNotif.sync', err);
    if (!silent) {
      _errorMessage = extractReadableApiError(err, fallback: 'Gagal memuat notifikasi dari server.');
    }
  }

  Future<void> _fetchAndReconcileSync({
    required String reqUid,
    required String auth,
    required int reqEpochStart,
  }) async {
    final wasInitialSyncDone = _hasInitialSync;
    final prevIds = {for (final m in _messages) m.id};
    if (_seenVer.isEmpty && reqUid.isNotEmpty) {
      _seenVer = await WidgetNotificationSeenPrefs.loadSeenVer(reqUid);
    }
    final sinceVer = (_lastVer.isEmpty || _messages.isEmpty) ? null : _lastVer;
    final res = await api!.fetchPersonalizedNotifications(authorizationHeader: auth, sinceVer: sinceVer);
    final nowUid = authSession?.currentSession?.userId.trim() ?? _activeUid;
    if (_disposed || (nowUid.isNotEmpty && reqUid != nowUid)) return;
    final out = reconcileRemoteNotificationSync(
      response: res,
      currentMessages: _messages,
      seenIds: _seenIds,
      recentRealtimeIds: _recentRealtimeIds,
      currentLastVer: _lastVer,
      currentSeenVer: _seenVer,
      hasInitialSync: _hasInitialSync,
      isBlockedOrMuted: _isSenderMutedOrBlocked,
      recentArrivedAt: _recentArrivedAt,
      seenTappedDuringFetch: _seenAckEpoch > reqEpochStart,
    );
    _applySyncOutcome(
      out: out,
      reqUid: reqUid,
      auth: auth,
      wasInitialSyncDone: wasInitialSyncDone,
      prevIds: prevIds,
    );
  }

  void _finishSyncCycle() {
    _isSyncing = _isLoading = false;
    if (!_disposed) notifyListeners();
    if (_resyncQueued && !_disposed) {
      _resyncQueued = false;
      unawaited(syncFromBackend(silent: true));
    }
  }

  Future<void> syncFromBackend({bool silent = false}) async {
    final session = authSession?.currentSession;
    final auth = session?.authorizationHeader ?? '';
    if (_disposed || api == null || auth.trim().isEmpty) return;
    if (_isSyncing) {
      _resyncQueued = true;
      return;
    }
    final reqUid = _resolveSyncUid(session);
    final reqEpochStart = _stateEpoch;
    if (reqUid.isNotEmpty && _activeUid != reqUid) _activeUid = reqUid;
    _isSyncing = true;
    if (!silent) {
      _isLoading = true;
      _errorMessage = null;
      notifyListeners();
    }
    try {
      await _fetchAndReconcileSync(reqUid: reqUid, auth: auth, reqEpochStart: reqEpochStart);
    } on ApiHttpException catch (err) {
      _recordSyncError(err, silent: silent);
    } on Exception catch (err) {
      _recordSyncError(err, silent: silent);
    } finally {
      _finishSyncCycle();
    }
  }

  void markNotificationsSeen() {
    _seenAckEpoch = ++_stateEpoch;
    for (final m in _messages) {
      _seenIds.add(m.id);
      _dispatchedOsIds.add(m.id);
    }
    final hadBanner = _activeBannerMessage != null || _osTrayMessages.isNotEmpty;
    _activeBannerMessage = null;
    _osTrayMessages.clear();
    unawaited(HomeWidgetPlatformBridge.cancelEnvelopeNotification());
    final uid = authSession?.currentSession?.userId.trim() ?? _activeUid, auth = authSession?.currentSession?.authorizationHeader ?? '';
    if (_lastVer.isNotEmpty) {
      _seenVer = _lastVer;
      if (uid.isNotEmpty) unawaited(WidgetNotificationSeenPrefs.saveSeenVer(uid, _seenVer));
    }
    if (api != null && auth.trim().isNotEmpty) unawaited(api!.markNotificationsSeen(authorizationHeader: auth, ver: _lastVer.isEmpty ? null : _lastVer).catchError((_) => <String, dynamic>{}));
    if (_hasUnreadDot || hadBanner) {
      _setUnreadDot(false);
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() { _disposed = true; _bindings.detach(); super.dispose(); }
}
