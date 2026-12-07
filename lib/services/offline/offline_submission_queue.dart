import 'package:flutter/foundation.dart';

import '../../models/incident.dart';
import '../api/api_http_exception.dart';
import '../api_client.dart';
import '../app_error_logger.dart';
import 'offline_blob_store.dart';
import 'offline_dispatch_helper.dart';
import 'offline_queue_storage.dart';
import 'queued_submission.dart';

class OfflineSubmissionQueue extends ChangeNotifier {
  final ApiClient api;
  final OfflineQueueStore _store;
  final List<QueuedSubmission> _items = [];
  bool _loaded = false;
  bool _flushing = false;
  bool _disposed = false;

  OfflineSubmissionQueue({
    required this.api,
    OfflineQueueStore? store,
  }) : _store = store ?? SecureOfflineQueueStore();

  List<QueuedSubmission> get pendingItems => List.unmodifiable(_items);
  int get pendingCount => _items.length;
  bool get isFlushing => _flushing;

  Future<void> initialize() async {
    if (_loaded) return;
    _items
      ..clear()
      ..addAll(await _store.loadAll());
    _loaded = true;
    _notify();
  }

  Future<void> enqueue(QueuedSubmission item) async {
    await initialize();
    _items.removeWhere((e) => e.idempotencyKey == item.idempotencyKey);
    _items.add(item);
    await _store.saveAll(_items);
    _notify();
  }

  Future<int> flush({
    String? authorizationHeader,
    void Function(Incident synced)? onSynced,
  }) async {
    await initialize();
    if (_flushing || _items.isEmpty) return 0;
    _flushing = true;
    _notify();
    var sent = 0;
    try {
      while (_items.isNotEmpty) {
        final head = _items.first;
        try {
          final response = await dispatchQueuedSubmission(api, head, authorizationHeader);
          await deleteOffloadedBlobs(head.payload);
          _items.removeAt(0);
          await _store.saveAll(_items);
          sent += 1;
          final tagged = Map<String, dynamic>.from(response)
            ..putIfAbsent('idempotency_key', () => head.idempotencyKey);
          onSynced?.call(Incident.fromMap(tagged));
        } on ApiHttpException catch (err) {
          if (await _handleFlushErr(head, err)) break;
        } on Exception catch (err) {
          if (await _handleFlushErr(head, err)) break;
        }
      }
    } finally {
      _flushing = false;
      _notify();
    }
    return sent;
  }

  Future<bool> _handleFlushErr(QueuedSubmission head, Object err) async {
    recordHandledError('OfflineQueue.flush', err);
    final isAuthExpired = err is ApiHttpException && err.statusCode == 401;
    if (isRetryableNetworkError(err) || isAuthExpired) {
      _items[0] = head.copyWith(attempts: head.attempts + 1, lastError: '$err');
      await _store.saveAll(_items);
      return true;
    }
    await deleteOffloadedBlobs(head.payload);
    _items.removeAt(0);
    await _store.saveAll(_items);
    return false;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
