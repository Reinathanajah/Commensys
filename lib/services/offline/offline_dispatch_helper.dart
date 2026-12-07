import '../api_client.dart';
import 'queued_submission.dart';

Future<Map<String, dynamic>> dispatchQueuedSubmission(
  ApiClient api,
  QueuedSubmission item,
  String? authorizationHeader,
) {
  final p = item.payload;
  if (item.type == 'sos') {
    return api.sendSos(
      idempotencyKey: item.idempotencyKey,
      latitude: (p['latitude'] as num).toDouble(),
      longitude: (p['longitude'] as num).toDouble(),
      accuracyM: (p['accuracy_m'] as num?)?.toDouble(),
      locationSource: p['location_source'] as String? ?? 'gps',
      category: p['category'] as String?,
      description: p['description'] as String?,
      reporterName: p['reporter_name'] as String? ?? 'pelapor',
      locationName: p['location_name'] as String?,
      photoData: p['photo_data'] as String?,
      photoMimeType: p['photo_mime_type'] as String?,
      videoUrl: p['video_url'] as String?,
      mediaItems: (p['media_items'] as List?)?.whereType<Map<dynamic, dynamic>>().map((e) => Map<String, dynamic>.from(e)).toList(),
      voiceData: p['voice_data'] as String?,
      voiceMimeType: p['voice_mime_type'] as String?,
      voiceDuration: p['voice_duration'] as String?,
      authorizationHeader: authorizationHeader,
    );
  }
  return api.createIncident(
    title: p['title'] as String? ?? 'Laporan',
    description: p['description'] as String? ?? '',
    category: p['category'] as String? ?? 'other',
    latitude: (p['latitude'] as num).toDouble(),
    longitude: (p['longitude'] as num).toDouble(),
    accuracyM: (p['accuracy_m'] as num?)?.toDouble(),
    locationSource: p['location_source'] as String? ?? 'gps',
    severity: p['severity'] as String? ?? 'medium',
    reporterName: p['reporter_name'] as String? ?? 'pelapor',
    locationName: p['location_name'] as String?,
    photoData: p['photo_data'] as String?,
    photoMimeType: p['photo_mime_type'] as String?,
    videoUrl: p['video_url'] as String?,
    mediaItems: (p['media_items'] as List?)?.whereType<Map<dynamic, dynamic>>().map((e) => Map<String, dynamic>.from(e)).toList(),
    voiceData: p['voice_data'] as String?,
    voiceMimeType: p['voice_mime_type'] as String?,
    voiceDuration: p['voice_duration'] as String?,
    idempotencyKey: item.idempotencyKey,
    authorizationHeader: authorizationHeader,
    channel: p['channel'] as String? ?? 'incident',
    quickSos: p['quick_sos'] == true,
  );
}
