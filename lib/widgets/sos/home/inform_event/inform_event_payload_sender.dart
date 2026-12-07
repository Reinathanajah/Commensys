import 'package:latlong2/latlong.dart';

import '../../../../models/incident.dart';
import '../../../../services/api_client.dart';
import '../../../../services/auth_session_service.dart';
import '../../../../services/live_location_controller.dart';
import '../../../../services/media_capture_service.dart';
import '../../../../services/reporter_coherence_controller.dart';

/// Shared submission dispatcher routing event payloads through coherence or raw ApiClient.
Future<Incident> submitReportPayload({
  required ApiClient api, required ReporterCoherenceController? coherence,
  required AuthSessionService? authSession, required LiveLocationController? liveLocation,
  required String title, required String description, required String category,
  required LatLng point, required String locSource, required double? accuracy,
  String? locationName, String? locationToken, CapturedPhoto? photo, String? photoUrl,
  String? videoUrl, List<Map<String, dynamic>>? mediaItems,
  String? voiceData, String? voiceMimeType, String? voiceUrl, String? voiceDuration,
  bool isQuickSos = false, String? channel, String? idempotencyKey,
}) async {
  final severity = isQuickSos ? 'critical' : (category == 'Kebakaran' || category == 'Medis' ? 'high' : 'medium');
  final resolvedChannel = channel ?? (isQuickSos ? 'sos' : 'incident');
  if (locSource == 'manual' && liveLocation != null) {
    await liveLocation.setManualPoint(point, locationName: locationName, waitForSync: false);
  }
  if (coherence != null) {
    return coherence.submitIncidentReport(
      title: title, description: description, category: category, severity: severity,
      photo: photo, photoUrl: photoUrl, videoUrl: videoUrl, mediaItems: mediaItems,
      voiceData: voiceData, voiceMimeType: voiceMimeType, voiceUrl: voiceUrl, voiceDuration: voiceDuration,
      overridePoint: point, overrideSource: locSource, overrideAccuracyM: locSource == 'gps' ? accuracy : null,
      locationName: locationName, locationToken: locationToken, idempotencyKey: idempotencyKey,
      channel: resolvedChannel, quickSos: isQuickSos,
    );
  }
  final session = authSession?.currentSession;
  final raw = await api.createIncident(
    title: title, description: description, category: category, latitude: point.latitude, longitude: point.longitude,
    accuracyM: locSource == 'gps' ? accuracy : null, locationSource: locSource, severity: severity,
    reporterName: session?.username ?? 'pelapor', locationName: locationName, locationToken: locationToken,
    photoData: (photoUrl != null && photoUrl.isNotEmpty) ? null : photo?.base64Data,
    photoMimeType: (photoUrl != null && photoUrl.isNotEmpty) ? null : photo?.mimeType,
    photoUrl: photoUrl, videoUrl: videoUrl, mediaItems: mediaItems,
    voiceData: (voiceUrl != null && voiceUrl.isNotEmpty) ? null : voiceData,
    voiceMimeType: (voiceUrl != null && voiceUrl.isNotEmpty) ? null : voiceMimeType,
    voiceUrl: voiceUrl, voiceDuration: voiceDuration, idempotencyKey: idempotencyKey,
    authorizationHeader: session?.authorizationHeader, channel: resolvedChannel, quickSos: isQuickSos,
  );
  return Incident.fromMap(raw);
}
