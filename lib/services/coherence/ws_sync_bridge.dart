import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../models/incident.dart';
import '../offline/offline_submission_queue.dart';
import '../websocket_service.dart';
import 'offline_fallback_helper.dart';
import 'pipeline_event_merger.dart';

class WsSyncBridge {
  final CoordinationSocket socket;
  final OfflineSubmissionQueue? offlineQueue;
  final void Function(Map<String, dynamic> event) onEvent;
  final Future<void> Function(String incidentId)? onReconcileIncident;
  final void Function(Map<String, dynamic> event)? onPresenceEvent;
  final void Function(Map<String, dynamic> event)? onAccountDeleted;
  final Future<void> Function() onReconnectOrResume;
  final String? Function() readAuthHeader;
  final void Function(Incident synced) onQueuedSynced;
  final bool Function()? hasActiveWork;
  final Duration fallbackPollInterval;

  StreamSubscription<Map<String, dynamic>>? _msgSub;
  VoidCallback? _connListener;
  CoherenceLifecycleObserver? _lifecycle;
  Timer? _fallbackTimer;
  bool _started = false;

  WsSyncBridge({
    required this.socket,
    required this.offlineQueue,
    required this.onEvent,
    this.onReconcileIncident,
    this.onPresenceEvent,
    this.onAccountDeleted,
    required this.onReconnectOrResume,
    required this.readAuthHeader,
    required this.onQueuedSynced,
    this.hasActiveWork,
    this.fallbackPollInterval = const Duration(seconds: 5),
  });

  void _syncFallbackTimer() {
    if (socket.isConnected || hasActiveWork == null) {
      _fallbackTimer?.cancel();
      _fallbackTimer = null;
      return;
    }
    _fallbackTimer ??= Timer.periodic(fallbackPollInterval, (_) {
      if (!socket.isConnected && (hasActiveWork?.call() ?? false)) {
        unawaited(onReconnectOrResume());
      }
    });
  }

  void _reconcileClusterIds(dynamic rawIds) {
    if (rawIds is! List) return;
    final ids = rawIds.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList();
    if (ids.length > 8) {
      unawaited(onReconnectOrResume());
      return;
    }
    for (final cid in ids) {
      onReconcileIncident?.call(cid);
    }
  }

  void _handleSocketFrame(Map<String, dynamic> frame) {
    final type = frame['type'] as String? ?? '';
    if (type == 'queue.refresh') {
      unawaited(onReconnectOrResume());
      return;
    }
    if (type.startsWith('incident.')) {
      final norm = normalizeIncidentWsFrame(frame);
      onEvent(norm);
      final purged = type == 'incident.purged' ||
          norm['purged'] == true ||
          norm['purged_by_admin'] == true ||
          norm['purged_by_reporter'] == true;
      if (purged) return;
      final id = (norm['id'] ?? '').toString().trim();
      id.isNotEmpty ? onReconcileIncident?.call(id) : _reconcileClusterIds(frame['incident_ids']);
      return;
    }
    if (type == 'presence.updated' || type == 'presence.offline') {
      onPresenceEvent?.call(frame);
    } else if (type == 'account.deleted') {
      onAccountDeleted?.call(frame);
    }
  }

  void start() {
    if (_started) return;
    _started = true;
    _msgSub = socket.messages.listen(_handleSocketFrame);
    _connListener = () {
      _syncFallbackTimer();
      if (socket.isConnected) {
        offlineQueue?.flush(
          authorizationHeader: readAuthHeader(),
          onSynced: onQueuedSynced,
        );
        onReconnectOrResume();
      }
    };
    socket.connectionState.addListener(_connListener!);
    if (socket.isConnected) {
      offlineQueue?.flush(authorizationHeader: readAuthHeader(), onSynced: onQueuedSynced);
    }
    _syncFallbackTimer();
    _lifecycle = CoherenceLifecycleObserver(onResume: () {
      onReconnectOrResume();
      offlineQueue?.flush(
        authorizationHeader: readAuthHeader(),
        onSynced: onQueuedSynced,
      );
    })
      ..attach();
  }

  void dispose() {
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
    _msgSub?.cancel();
    _msgSub = null;
    if (_connListener != null) {
      socket.connectionState.removeListener(_connListener!);
      _connListener = null;
    }
    _lifecycle?.detach();
    _lifecycle = null;
  }
}
