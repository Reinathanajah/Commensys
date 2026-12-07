import 'dart:async';

import 'package:flutter/widgets.dart';

import '../api/api_http_exception.dart';
import '../api_client.dart';
import '../app_error_logger.dart';
import '../auth_session_service.dart';
import '../websocket_service.dart';

class UserRelationsController extends ChangeNotifier {
  final ApiClient api;
  final AuthSessionService? authSession;
  final CoordinationSocket? socket;
  final bool enablePeriodicSync;

  final Set<String> _mutedUsers = <String>{};
  final Set<String> _blockedUsers = <String>{};
  final Set<String> _blockedByUsers = <String>{};
  final Set<String> _eventCallBlocks = <String>{};
  final Map<String, ({bool active, int seq})> _inFlight = <String, ({bool active, int seq})>{};
  VoidCallback? onAuthorUnhidden;

  StreamSubscription<Map<String, dynamic>>? _wsSub;
  VoidCallback? _sessionListener, _connListener;
  Timer? _syncTimer;
  String _boundUid = '';
  int _version = 0, _opSeq = 0;
  bool _disposed = false;

  UserRelationsController({required this.api, this.authSession, this.socket, bool? enablePeriodicSync})
      : enablePeriodicSync = enablePeriodicSync ?? !WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding') {
    _boundUid = authSession?.currentSession?.userId ?? '';
    _sessionListener = _onSessionChanged;
    authSession?.sessionListenable.addListener(_sessionListener!);
    _wsSub = socket?.messages.listen(_onWsFrame);
    if (socket != null) {
      _connListener = () { if (socket!.isConnected && (authSession?.isAuthenticated ?? false)) unawaited(refresh()); };
      socket!.connectionState.addListener(_connListener!);
    }
    if (this.enablePeriodicSync) {
      _syncTimer = Timer.periodic(const Duration(seconds: 30), (_) { if (!_disposed && (authSession?.isAuthenticated ?? false)) unawaited(refresh()); });
    }
    if (_boundUid.isNotEmpty) unawaited(refresh());
  }

  Set<String> get mutedUsers => Set.unmodifiable(_mutedUsers);
  Set<String> get blockedUsers => Set.unmodifiable(_blockedUsers);
  Set<String> get blockedByUsers => Set.unmodifiable(_blockedByUsers);
  Set<String> get eventCallBlocks => Set.unmodifiable(_eventCallBlocks);
  int get version => _version;

  static String _evKey(String eventId, String userId) => '${eventId.trim().toLowerCase()}|${userId.trim().toLowerCase()}';

  bool _has(Set<String> set, String? ref) {
    final c = (ref ?? '').trim().toLowerCase();
    return c.isNotEmpty && set.any((x) => x.trim().toLowerCase() == c);
  }

  bool isMuted(String? userRef) => _has(_mutedUsers, userRef);
  bool isCallBlockedByMe(String? userRef) => _has(_blockedUsers, userRef);
  bool isEventCallBlockedByMe(String? userRef, String? eventId) {
    final u = (userRef ?? '').trim(), e = (eventId ?? '').trim();
    return u.isNotEmpty && e.isNotEmpty && _eventCallBlocks.contains(_evKey(e, u));
  }
  bool isAnyCallBlockedByMe(String? userRef, {String? eventId}) =>
      isCallBlockedByMe(userRef) || (eventId != null && isEventCallBlockedByMe(userRef, eventId));
  bool isBlockedByTarget(String? userRef) => _has(_blockedByUsers, userRef);
  bool isCallBlockedWith(String? userRef) => isCallBlockedByMe(userRef);
  bool isAuthorHidden(String? userRef) => isMuted(userRef);

  void _onSessionChanged() {
    final nextUid = authSession?.currentSession?.userId ?? '';
    if (nextUid == _boundUid) return;
    _boundUid = nextUid;
    _mutedUsers.clear(); _blockedUsers.clear(); _blockedByUsers.clear(); _eventCallBlocks.clear(); _inFlight.clear(); _version = 0;
    if (!_disposed) notifyListeners();
    if (nextUid.isNotEmpty) unawaited(refresh());
  }

  static Set<String> _parseTrimmedSet(dynamic raw) {
    if (raw is! List) return <String>{};
    return {
      for (final e in raw)
        if (e.toString().trim().isNotEmpty) e.toString().trim(),
    };
  }

  static void _applySetToggle(Set<String> target, String subject, bool active) {
    if (active) {
      target.add(subject);
    } else {
      target.remove(subject);
    }
  }

  static Set<String> _parseEventBlocks(dynamic raw) {
    if (raw is! List) return <String>{};
    final out = <String>{};
    for (final item in raw) {
      if (item is Map) {
        final ev = (item['event_id'] ?? item['eventId'] ?? '').toString().trim();
        final u = (item['blocked_user_id'] ?? item['blockedUserId'] ?? '').toString().trim();
        if (ev.isNotEmpty && u.isNotEmpty) out.add(_evKey(ev, u));
      }
    }
    return out;
  }

  void _applyWsRelationDelta(String rel, String subject, bool active, {String eventId = ''}) {
    if (rel == 'mute' && !_inFlight.containsKey('mute:$subject')) {
      final wasMuted = isMuted(subject);
      _applySetToggle(_mutedUsers, subject, active);
      if (wasMuted && !active) onAuthorUnhidden?.call();
    } else if (rel == 'block' && !_inFlight.containsKey('block:$subject')) {
      _applySetToggle(_blockedUsers, subject, active);
    } else if (rel == 'event_call_block' && eventId.isNotEmpty) {
      final ek = _evKey(eventId, subject);
      if (!_inFlight.containsKey('evblk:$ek')) _applySetToggle(_eventCallBlocks, ek, active);
    } else if (rel == 'blocked_by') {
      _applySetToggle(_blockedByUsers, subject, active);
    }
  }

  void _onWsFrame(Map<String, dynamic> frame) {
    if (frame['type'] != 'user.relation_updated') return;
    final currentUid = authSession?.currentSession?.userId ?? '';
    final target = frame['target_user_id']?.toString().trim() ?? '';
    if (currentUid.isNotEmpty && target.isNotEmpty && target != currentUid) return;
    final subject = frame['subject_user_id']?.toString().trim() ?? '';
    if (subject.isEmpty) return;
    final evId = frame['event_id']?.toString().trim() ?? '';
    _applyWsRelationDelta(frame['relation']?.toString() ?? '', subject, frame['active'] == true, eventId: evId);
    final ver = (frame['version'] as num?)?.toInt() ?? 0;
    if (ver > _version) _version = ver;
    if (!_disposed) notifyListeners();
  }

  void _reapplyInFlightOverrides(Set<String> nextMuted, Set<String> nextBlk, Set<String> nextEvBlk) {
    _inFlight.forEach((k, op) {
      final i = k.indexOf(':');
      if (i <= 0) return;
      final prefix = k.substring(0, i), val = k.substring(i + 1);
      final target = prefix == 'mute' ? nextMuted : (prefix == 'evblk' ? nextEvBlk : nextBlk);
      _applySetToggle(target, val, op.active);
    });
  }

  Future<void> refresh() async {
    final auth = authSession?.currentSession?.authorizationHeader ?? '';
    if (auth.isEmpty || _disposed) return;
    try {
      final raw = await api.fetchUserRelations(authorizationHeader: auth);
      if (_disposed) return;
      final nextMuted = _parseTrimmedSet(raw['muted_users']);
      final nextBlk = _parseTrimmedSet(raw['blocked_users']);
      final nextBlkBy = _parseTrimmedSet(raw['blocked_by_users']);
      final nextEvBlk = _parseEventBlocks(raw['event_call_blocks']);
      _reapplyInFlightOverrides(nextMuted, nextBlk, nextEvBlk);
      _mutedUsers..clear()..addAll(nextMuted);
      _blockedUsers..clear()..addAll(nextBlk);
      _blockedByUsers..clear()..addAll(nextBlkBy);
      _eventCallBlocks..clear()..addAll(nextEvBlk);
      final ver = (raw['version'] as num?)?.toInt() ?? 0;
      if (ver > _version) _version = ver;
      notifyListeners();
    } on ApiHttpException catch (err) {
      recordHandledError('Relations.refresh', err);
    } on Exception catch (err) {
      recordHandledError('Relations.refresh', err);
    }
  }

  Future<bool> setMute(String targetUserId, bool mute) async {
    final ok = await _mutateRelation(kind: 'mute', targetId: targetUserId, active: mute, targetSet: _mutedUsers, rpc: (id, auth) => api.setUserEventMute(targetUserId: id, mute: mute, authorizationHeader: auth));
    if (ok) onAuthorUnhidden?.call();
    return ok;
  }

  Future<bool> setBlockCall(String targetUserId, bool block) => _mutateRelation(kind: 'block', targetId: targetUserId, active: block, targetSet: _blockedUsers, rpc: (id, auth) => api.setUserCallBlock(targetUserId: id, block: block, authorizationHeader: auth));

  Future<bool> setEventCallBlock(String eventId, String targetUserId, bool block) {
    final cleanEv = eventId.trim(), cleanUid = targetUserId.trim();
    if (cleanEv.isEmpty || cleanUid.isEmpty) return Future<bool>.value(false);
    return _mutateRelation(
      kind: 'evblk',
      targetId: _evKey(cleanEv, cleanUid),
      active: block,
      targetSet: _eventCallBlocks,
      rpc: (_, auth) => api.setEventCallBlock(eventId: cleanEv, targetUserId: cleanUid, block: block, authorizationHeader: auth),
    );
  }

  Future<bool> _mutateRelation({
    required String kind, required String targetId, required bool active, required Set<String> targetSet,
    required Future<Map<String, dynamic>> Function(String id, String auth) rpc,
  }) async {
    final cleanId = targetId.trim(), auth = authSession?.currentSession?.authorizationHeader ?? '';
    if (cleanId.isEmpty || auth.isEmpty || cleanId == _boundUid) return false;
    final key = '$kind:$cleanId', seq = ++_opSeq, wasActive = targetSet.contains(cleanId);
    _inFlight[key] = (active: active, seq: seq);
    active ? targetSet.add(cleanId) : targetSet.remove(cleanId);
    if (!_disposed) notifyListeners();
    try {
      final res = await rpc(cleanId, auth);
      final ver = (res['version'] as num?)?.toInt() ?? 0;
      if (ver > _version) _version = ver;
      return true;
    } on ApiHttpException catch (err) {
      return _rollbackMutation(key: key, seq: seq, cleanId: cleanId, wasActive: wasActive, targetSet: targetSet, err: err);
    } on Exception catch (err) {
      return _rollbackMutation(key: key, seq: seq, cleanId: cleanId, wasActive: wasActive, targetSet: targetSet, err: err);
    } finally {
      if (_inFlight[key]?.seq == seq) _inFlight.remove(key);
    }
  }

  bool _rollbackMutation({required String key, required int seq, required String cleanId, required bool wasActive, required Set<String> targetSet, required Object err}) {
    recordHandledError('Relations.mutate', err);
    if (_inFlight[key]?.seq == seq) { wasActive ? targetSet.add(cleanId) : targetSet.remove(cleanId); }
    if (!_disposed) notifyListeners();
    return false;
  }

  @override
  void dispose() {
    _disposed = true;
    _syncTimer?.cancel();
    if (_connListener != null) socket?.connectionState.removeListener(_connListener!);
    if (_sessionListener != null) authSession?.sessionListenable.removeListener(_sessionListener!);
    _wsSub?.cancel();
    super.dispose();
  }
}
