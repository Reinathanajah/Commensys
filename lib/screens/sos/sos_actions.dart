import 'dart:convert';
import 'dart:typed_data';

import '../../models/incident.dart';
import '../../services/api_client.dart';
import '../../services/app_error_logger.dart';
import '../../services/auth_session_service.dart';
import '../../services/live_location_controller.dart';
import '../../services/media_capture_service.dart';
import '../../services/reporter_coherence_controller.dart';
import 'package:latlong2/latlong.dart';

typedef ResolvedLoc = ({LatLng point, String source, double? accuracy});

Future<ResolvedLoc> resolveSosLocationAsync(
  LiveLocationController? live,
) async {
  if (live != null && live.currentPoint == null) {
    await live.acquireInitialPosition(requestPermission: true);
  }
  if (live != null && live.currentPoint != null) {
    final source = live.locationSource == 'manual' ? 'manual' : 'gps';
    return (
      point: live.currentPoint!,
      source: source,
      accuracy: source == 'gps' ? live.accuracyM : null,
    );
  }
  throw StateError('Lokasi GPS belum dikonfirmasi. Aktifkan GPS atau pilih pin manual.');
}

Future<Incident> dispatchSosOrVoiceIncident({
  required ApiClient api,
  required ReporterCoherenceController? coherence,
  required AuthSessionService? authSession,
  required LiveLocationController? liveLocation,
  required int fallbackGpsAccuracy,
  required String idempotencyKey,
  required String? category,
  required String description,
  String? voiceData,
  String? voiceMimeType,
  String? voiceDuration,
}) async {
  if (coherence != null) {
    return coherence.dispatchSos(
      idempotencyKey: idempotencyKey,
      category: category,
      description: description,
      voiceData: voiceData,
      voiceMimeType: voiceMimeType,
      voiceDuration: voiceDuration,
    );
  }
  final loc = await resolveSosLocationAsync(liveLocation);
  final username = authSession?.currentSession?.username ?? 'pelapor';
  final response = await api.sendSos(
    idempotencyKey: idempotencyKey,
    latitude: loc.point.latitude,
    longitude: loc.point.longitude,
    accuracyM: loc.accuracy,
    locationSource: loc.source,
    category: category ?? 'sos',
    description: description,
    reporterName: username,
    voiceData: voiceData,
    voiceMimeType: voiceMimeType,
    voiceDuration: voiceDuration,
    authorizationHeader: authSession?.currentSession?.authorizationHeader,
  );
  return Incident.fromMap(response);
}

Future<Incident> submitSosFormIncident({
  required ApiClient api, required ReporterCoherenceController? coherence,
  required AuthSessionService? authSession, required LiveLocationController? liveLocation,
  required int fallbackGpsAccuracy, required String title, required String narrative,
  required String category, CapturedPhoto? photo, String? photoData, String? photoMimeType,
  String? videoUrl, List<Map<String, dynamic>>? mediaItems,
  String? voiceData, String? voiceMimeType, String? voiceDuration,
}) async {
  final severity = category == 'Kebakaran' || category == 'Medis' ? 'high' : 'medium';
  final resolvedPhotoData = photo?.base64Data ?? photoData;
  final resolvedPhotoMime = photo?.mimeType ?? photoMimeType;
  final resolvedPhoto = photo ?? (resolvedPhotoData != null && resolvedPhotoData.isNotEmpty
      ? CapturedPhoto(path: '', bytes: _decodePhotoBytes(resolvedPhotoData), base64Data: resolvedPhotoData, mimeType: resolvedPhotoMime ?? 'image/jpeg')
      : null);
  if (coherence != null) {
    return coherence.submitIncidentReport(
      title: title, description: narrative, category: category, severity: severity, photo: resolvedPhoto,
      videoUrl: videoUrl, mediaItems: mediaItems, voiceData: voiceData, voiceMimeType: voiceMimeType, voiceDuration: voiceDuration,
    );
  }
  final loc = await resolveSosLocationAsync(liveLocation);
  final username = authSession?.currentSession?.username ?? 'pelapor';
  final response = await api.createIncident(
    title: title, description: narrative, category: category, latitude: loc.point.latitude, longitude: loc.point.longitude,
    accuracyM: loc.accuracy, locationSource: loc.source, severity: severity, reporterName: username,
    photoData: resolvedPhotoData, photoMimeType: resolvedPhotoMime, videoUrl: videoUrl, mediaItems: mediaItems,
    voiceData: voiceData, voiceMimeType: voiceMimeType, voiceDuration: voiceDuration, authorizationHeader: authSession?.currentSession?.authorizationHeader,
  );
  return Incident.fromMap(response);
}

Uint8List _decodePhotoBytes(String raw) {
  final idx = raw.indexOf(',');
  final payload = idx >= 0 ? raw.substring(idx + 1) : raw;
  try {
    return base64Decode(payload);
  } on FormatException catch (err) {
    ignoreExpectedCleanup('SosPhotoDecode', err);
    return Uint8List(0);
  }
}
