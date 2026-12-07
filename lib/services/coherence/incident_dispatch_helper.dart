import 'package:latlong2/latlong.dart';

import '../../models/incident.dart';
import '../api/api_http_exception.dart';
import '../api_client.dart';
import '../app_error_logger.dart';
import '../auth_session_service.dart';
import '../live_location_controller.dart';
import '../media_capture_service.dart';
import '../offline/offline_submission_queue.dart';
import 'offline_fallback_helper.dart';

Future<({LatLng point, String source, double? accuracy})> _resolveSosLocation(
  LiveLocationController liveLocation,
  LatLng? fallbackPoint,
) async {
  var point = liveLocation.currentPoint;
  var source = liveLocation.locationSource;
  var accuracy = liveLocation.accuracyM;
  if (point == null) {
    point = await liveLocation.acquireInitialPosition(requestPermission: true);
    source = liveLocation.locationSource;
    accuracy = liveLocation.accuracyM;
  }
  if (point == null && fallbackPoint != null) {
    point = fallbackPoint;
    source = 'manual';
    accuracy = null;
  }
  if (point == null || (source != 'gps' && source != 'manual')) {
    throw StateError('Lokasi aktual belum tersedia. Aktifkan GPS atau pilih pin manual terlebih dahulu.');
  }
  return (point: point, source: source, accuracy: accuracy);
}

Map<String, dynamic> _buildOfflineSosPayload({
  required LatLng point,
  required String source,
  required double? accuracy,
  required String? category,
  required String? description,
  required String reporterName,
  required String? locationName,
  required CapturedPhoto? photo,
  required String? videoUrl,
  required List<Map<String, dynamic>>? mediaItems,
  required String? voiceData,
  required String? voiceMimeType,
  required String? voiceDuration,
}) => <String, dynamic>{
  'latitude': point.latitude,
  'longitude': point.longitude,
  'accuracy_m': accuracy,
  'location_source': source,
  'category': (category != null && category.isNotEmpty) ? category.toLowerCase() : 'sos',
  'description': description ?? '',
  'reporter_name': reporterName,
  'location_name': locationName,
  'photo_data': photo?.base64Data,
  'photo_mime_type': photo?.mimeType,
  if (videoUrl != null && videoUrl.isNotEmpty) 'video_url': videoUrl,
  if (mediaItems != null && mediaItems.isNotEmpty) 'media_items': mediaItems,
  'voice_data': voiceData,
  'voice_mime_type': voiceMimeType,
  'voice_duration': voiceDuration,
  'tz_offset_minutes': DateTime.now().timeZoneOffset.inMinutes,
  'tz_name': DateTime.now().timeZoneName,
};

Incident _decodeCreatedSosIncident(
  Map<String, dynamic> payload,
  AuthSession? session,
  String? locationName,
) => Incident.fromMap({
  ...payload,
  'reporter_phone': session?.phone ?? payload['reporter_phone'],
  if (payload['reporter_ref'] == null && session?.userId != null) 'reporter_ref': session!.userId,
  if (locationName != null && payload['location_name'] == null) 'location_name': locationName,
});

Future<Incident?> _tryEnqueueOfflineSos(
  Object err, {
  required OfflineSubmissionQueue? offlineQueue,
  required String idempotencyKey,
  required Map<String, dynamic> rawPayload,
  required AuthSession? session,
}) async {
  recordHandledError('DispatchSos', err);
  if (offlineQueue == null || !isRetryableNetworkError(err)) return null;
  return enqueueOfflineSubmission(
    queue: offlineQueue,
    type: 'sos',
    idempotencyKey: idempotencyKey,
    payload: rawPayload,
    reporterPhone: session?.phone ?? '-',
    reporterRef: session?.userId,
  );
}

Future<Incident> sendCoherentSos({
  required ApiClient api,
  required AuthSessionService authSession,
  required LiveLocationController liveLocation,
  required String idempotencyKey,
  OfflineSubmissionQueue? offlineQueue,
  String? category,
  String? description,
  CapturedPhoto? photo,
  String? photoUrl,
  String? videoUrl,
  List<Map<String, dynamic>>? mediaItems,
  String? voiceData,
  String? voiceMimeType,
  String? voiceUrl,
  String? voiceDuration,
  LatLng? fallbackPoint,
}) async {
  final loc = await _resolveSosLocation(liveLocation, fallbackPoint);
  final session = authSession.currentSession;
  final display = session?.displayName.trim() ?? '';
  final reporterName = display.isNotEmpty ? display : (session?.username ?? 'pelapor');
  final rawPayload = _buildOfflineSosPayload(
    point: loc.point,
    source: loc.source,
    accuracy: loc.accuracy,
    category: category,
    description: description,
    reporterName: reporterName,
    locationName: liveLocation.locationName,
    photo: photo,
    videoUrl: videoUrl,
    mediaItems: mediaItems,
    voiceData: voiceData,
    voiceMimeType: voiceMimeType,
    voiceDuration: voiceDuration,
  );
  final hasPhotoUrl = photoUrl != null && photoUrl.isNotEmpty;
  final hasVoiceUrl = voiceUrl != null && voiceUrl.isNotEmpty;
  try {
    final payload = await api.sendSos(
      idempotencyKey: idempotencyKey,
      latitude: loc.point.latitude,
      longitude: loc.point.longitude,
      accuracyM: loc.accuracy,
      locationSource: loc.source,
      category: category,
      description: description,
      reporterName: reporterName,
      locationName: liveLocation.locationName,
      photoData: hasPhotoUrl ? null : photo?.base64Data,
      photoMimeType: hasPhotoUrl ? null : photo?.mimeType,
      photoUrl: photoUrl,
      videoUrl: videoUrl,
      mediaItems: mediaItems,
      voiceData: hasVoiceUrl ? null : voiceData,
      voiceMimeType: hasVoiceUrl ? null : voiceMimeType,
      voiceUrl: voiceUrl,
      voiceDuration: voiceDuration,
      authorizationHeader: session?.authorizationHeader,
    );
    return _decodeCreatedSosIncident(payload, session, liveLocation.locationName);
  } on ApiHttpException catch (err) {
    final queued = await _tryEnqueueOfflineSos(err, offlineQueue: offlineQueue, idempotencyKey: idempotencyKey, rawPayload: rawPayload, session: session);
    if (queued != null) return queued;
    rethrow;
  } on Exception catch (err) {
    final queued = await _tryEnqueueOfflineSos(err, offlineQueue: offlineQueue, idempotencyKey: idempotencyKey, rawPayload: rawPayload, session: session);
    if (queued != null) return queued;
    rethrow;
  }
}
