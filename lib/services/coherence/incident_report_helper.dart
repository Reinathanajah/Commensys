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

Future<({LatLng point, String source, double? accuracy})> _resolveReportLocation(
  LiveLocationController liveLocation, {
  LatLng? overridePoint,
  String? overrideSource,
  double? overrideAccuracyM,
}) async {
  var point = overridePoint ?? liveLocation.currentPoint;
  var source = overrideSource ?? liveLocation.locationSource;
  var accuracy = overrideAccuracyM ?? liveLocation.accuracyM;
  if (point == null) {
    point = await liveLocation.acquireInitialPosition(requestPermission: true);
    source = liveLocation.locationSource;
    accuracy = liveLocation.accuracyM;
  }
  if (point == null || (source != 'gps' && source != 'manual')) {
    throw StateError('Lokasi kejadian belum dikonfirmasi. Ambil GPS atau pilih pin manual.');
  }
  return (point: point, source: source, accuracy: accuracy);
}

Map<String, dynamic> _buildOfflineReportPayload({
  required String title,
  required String description,
  required String category,
  required String severity,
  required LatLng point,
  required String source,
  required double? accuracy,
  required String reporterName,
  required String? locationName,
  required String? locationToken,
  required CapturedPhoto? photo,
  required String? videoUrl,
  required List<Map<String, dynamic>>? mediaItems,
  required String? voiceData,
  required String? voiceMimeType,
  required String? voiceDuration,
  required String channel,
  required bool quickSos,
}) => <String, dynamic>{
  'title': title,
  'description': description,
  'category': category.toLowerCase(),
  'severity': severity.toLowerCase(),
  'latitude': point.latitude,
  'longitude': point.longitude,
  'accuracy_m': source == 'gps' ? accuracy : null,
  'location_source': source,
  'reporter_name': reporterName,
  'location_name': locationName,
  if (locationToken != null && locationToken.isNotEmpty) 'location_token': locationToken,
  'photo_data': photo?.base64Data,
  'photo_mime_type': photo?.mimeType,
  if (videoUrl != null && videoUrl.isNotEmpty) 'video_url': videoUrl,
  if (mediaItems != null && mediaItems.isNotEmpty) 'media_items': mediaItems,
  'voice_data': voiceData,
  'voice_mime_type': voiceMimeType,
  'voice_duration': voiceDuration,
  if (channel != 'incident') 'channel': channel,
  if (quickSos) 'quick_sos': true,
  'tz_offset_minutes': DateTime.now().timeZoneOffset.inMinutes,
  'tz_name': DateTime.now().timeZoneName,
};

Incident _decodeCreatedReportIncident(Map<String, dynamic> payload, AuthSession? session) => Incident.fromMap({
  ...payload,
  'reporter_phone': session?.phone ?? payload['reporter_phone'],
  if (payload['reporter_ref'] == null && session?.userId != null) 'reporter_ref': session!.userId,
});

Future<Incident?> _tryEnqueueOfflineReport(
  Object err, {
  required OfflineSubmissionQueue? offlineQueue,
  required String effectiveKey,
  required Map<String, dynamic> rawPayload,
  required AuthSession? session,
}) async {
  recordHandledError('ReportIncident', err);
  if (offlineQueue == null || !isRetryableNetworkError(err)) return null;
  return enqueueOfflineSubmission(
    queue: offlineQueue,
    type: 'incident',
    idempotencyKey: effectiveKey,
    payload: rawPayload,
    reporterPhone: session?.phone ?? '-',
    reporterRef: session?.userId,
  );
}

Future<Incident> sendCoherentIncidentReport({
  required ApiClient api,
  required AuthSessionService authSession,
  required LiveLocationController liveLocation,
  OfflineSubmissionQueue? offlineQueue,
  String? idempotencyKey,
  required String title,
  required String description,
  required String category,
  required String severity,
  CapturedPhoto? photo,
  String? photoUrl,
  String? videoUrl,
  List<Map<String, dynamic>>? mediaItems,
  String? voiceData,
  String? voiceMimeType,
  String? voiceUrl,
  String? voiceDuration,
  LatLng? overridePoint,
  String? overrideSource,
  double? overrideAccuracyM,
  String? locationName,
  String? locationToken,
  String channel = 'incident',
  bool quickSos = false,
}) async {
  final loc = await _resolveReportLocation(
    liveLocation,
    overridePoint: overridePoint,
    overrideSource: overrideSource,
    overrideAccuracyM: overrideAccuracyM,
  );
  final session = authSession.currentSession;
  final display = session?.displayName.trim() ?? '';
  final reporterName = display.isNotEmpty ? display : (session?.username ?? 'pelapor');
  final resolvedLocationName = locationName ?? liveLocation.locationName;
  final effectiveKey = idempotencyKey ?? 'inc-${DateTime.now().microsecondsSinceEpoch}';
  final rawPayload = _buildOfflineReportPayload(
    title: title,
    description: description,
    category: category,
    severity: severity,
    point: loc.point,
    source: loc.source,
    accuracy: loc.accuracy,
    reporterName: reporterName,
    locationName: resolvedLocationName,
    locationToken: locationToken,
    photo: photo,
    videoUrl: videoUrl,
    mediaItems: mediaItems,
    voiceData: voiceData,
    voiceMimeType: voiceMimeType,
    voiceDuration: voiceDuration,
    channel: channel,
    quickSos: quickSos,
  );
  final hasPhotoUrl = photoUrl != null && photoUrl.isNotEmpty;
  final hasVoiceUrl = voiceUrl != null && voiceUrl.isNotEmpty;
  try {
    final payload = await api.createIncident(
      title: title,
      description: description,
      category: category,
      latitude: loc.point.latitude,
      longitude: loc.point.longitude,
      accuracyM: loc.source == 'gps' ? loc.accuracy : null,
      locationSource: loc.source,
      severity: severity,
      reporterName: reporterName,
      locationName: resolvedLocationName,
      locationToken: locationToken,
      photoData: hasPhotoUrl ? null : photo?.base64Data,
      photoMimeType: hasPhotoUrl ? null : photo?.mimeType,
      photoUrl: photoUrl,
      videoUrl: videoUrl,
      mediaItems: mediaItems,
      voiceData: hasVoiceUrl ? null : voiceData,
      voiceMimeType: hasVoiceUrl ? null : voiceMimeType,
      voiceUrl: voiceUrl,
      voiceDuration: voiceDuration,
      idempotencyKey: effectiveKey,
      authorizationHeader: session?.authorizationHeader,
      channel: channel,
      quickSos: quickSos,
    );
    return _decodeCreatedReportIncident(payload, session);
  } on ApiHttpException catch (err) {
    final queued = await _tryEnqueueOfflineReport(err, offlineQueue: offlineQueue, effectiveKey: effectiveKey, rawPayload: rawPayload, session: session);
    if (queued != null) return queued;
    rethrow;
  } on Exception catch (err) {
    final queued = await _tryEnqueueOfflineReport(err, offlineQueue: offlineQueue, effectiveKey: effectiveKey, rawPayload: rawPayload, session: session);
    if (queued != null) return queued;
    rethrow;
  }
}
