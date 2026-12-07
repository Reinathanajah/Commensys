import 'package:flutter/widgets.dart';

import '../../models/incident.dart';
import '../offline/queued_submission.dart';
import '../offline/offline_submission_queue.dart';

Future<Incident> enqueueOfflineSubmission({
  required OfflineSubmissionQueue queue,
  required String type,
  required String idempotencyKey,
  required Map<String, dynamic> payload,
  required String reporterPhone,
  String? reporterRef,
}) async {
  await queue.enqueue(
    QueuedSubmission(
      type: type,
      idempotencyKey: idempotencyKey,
      payload: payload,
      queuedAt: DateTime.now().toUtc(),
    ),
  );
  return Incident(
    id: 'offline-$idempotencyKey',
    title: (payload['title'] as String?) ?? (type == 'sos' ? 'SOS' : 'Laporan'),
    description: (payload['description'] as String?) ?? '',
    category: (payload['category'] as String?) ?? (type == 'sos' ? 'sos' : 'other'),
    urgency: type == 'sos' ? 'P1' : 'P3',
    status: 'queued_offline',
    latitude: (payload['latitude'] as num).toDouble(),
    longitude: (payload['longitude'] as num).toDouble(),
    accuracyM: (payload['accuracy_m'] as num?)?.toDouble(),
    locationName: (payload['location_name'] as String?) ?? 'Lokasi Terdeteksi',
    locationSource: (payload['location_source'] as String?) ?? 'gps',
    createdAt: DateTime.now().toUtc(),
    isVoiceNote: payload['voice_data'] != null || payload['voice_duration'] != null,
    voiceDuration: payload['voice_duration']?.toString(),
    reporterName: (payload['reporter_name'] as String?) ?? 'pelapor',
    reporterPhone: reporterPhone,
    reporterRef: reporterRef,
  );
}

class CoherenceLifecycleObserver with WidgetsBindingObserver {
  final VoidCallback onResume;
  bool _registered = false;

  CoherenceLifecycleObserver({required this.onResume});

  void attach() {
    if (_registered) return;
    WidgetsBinding.instance.addObserver(this);
    _registered = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      onResume();
    }
  }

  void detach() {
    if (!_registered) return;
    WidgetsBinding.instance.removeObserver(this);
    _registered = false;
  }
}
