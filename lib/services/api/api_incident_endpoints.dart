part of '../api_client.dart';

extension ApiIncidentEndpoints on ApiClient {
  Future<List<Map<String, dynamic>>> fetchIncidents({required String authorizationHeader, String? sort, bool recommendedOnly = false}) {
    final params = <String, String>{if (sort != null && sort.isNotEmpty) 'sort': sort, if (recommendedOnly) 'recommended_only': 'true'};
    final path = params.isEmpty ? '/api/incidents' : Uri(path: '/api/incidents', queryParameters: params).toString();
    return _getList(path, authorizationHeader: authorizationHeader);
  }

  Future<List<Map<String, dynamic>>> fetchRecommendedIncidents({required String authorizationHeader}) =>
      _getList('/api/incidents/recommended', authorizationHeader: authorizationHeader);

  Future<Map<String, dynamic>> fetchIncident({required String ticketId, required String authorizationHeader}) =>
      _getMap('/api/incidents/$ticketId', authorizationHeader: authorizationHeader);

  Future<Map<String, dynamic>> createIncident({
    required String title, required String description, required String category,
    required double latitude, required double longitude, double? accuracyM, required String locationSource,
    required String severity, required String reporterName, String? locationName, String? locationToken,
    String? photoData, String? photoMimeType, String? photoUrl, String? videoUrl, List<Map<String, dynamic>>? mediaItems,
    String? voiceData, String? voiceMimeType, String? voiceUrl, String? voiceDuration,
    String? idempotencyKey, String? authorizationHeader, String channel = 'incident', bool quickSos = false,
    String endpoint = '/api/incidents',
  }) => _postMap(
        endpoint,
        authorizationHeader: authorizationHeader,
        extraHeaders: (idempotencyKey != null && idempotencyKey.isNotEmpty) ? {'Idempotency-Key': idempotencyKey} : null,
        timeout: const Duration(seconds: 30),
        body: buildCreateIncidentBody(
          title: title, description: description, category: category, latitude: latitude, longitude: longitude,
          accuracyM: accuracyM, locationSource: locationSource, severity: severity, reporterName: reporterName,
          locationName: locationName, locationToken: locationToken, photoData: photoData, photoMimeType: photoMimeType,
          photoUrl: photoUrl, videoUrl: videoUrl, mediaItems: mediaItems, voiceData: voiceData, voiceMimeType: voiceMimeType,
          voiceUrl: voiceUrl, voiceDuration: voiceDuration, channel: channel, quickSos: quickSos,
        ),
      );

  Future<Map<String, dynamic>> sendSos({
    required String idempotencyKey, required double latitude, required double longitude, double? accuracyM,
    required String locationSource, String? category, String? description, required String reporterName,
    String? locationName, String? locationToken, String? photoData, String? photoMimeType, String? photoUrl,
    String? videoUrl, List<Map<String, dynamic>>? mediaItems, String? voiceData, String? voiceMimeType,
    String? voiceUrl, String? voiceDuration, String? authorizationHeader,
  }) => _postMap(
        '/api/sos',
        authorizationHeader: authorizationHeader,
        extraHeaders: {'Idempotency-Key': idempotencyKey},
        timeout: const Duration(seconds: 30),
        body: buildSosPayloadBody(
          latitude: latitude, longitude: longitude, accuracyM: accuracyM, locationSource: locationSource,
          category: category, description: description, reporterName: reporterName, locationName: locationName,
          locationToken: locationToken, photoData: photoData, photoMimeType: photoMimeType, photoUrl: photoUrl,
          videoUrl: videoUrl, mediaItems: mediaItems, voiceData: voiceData, voiceMimeType: voiceMimeType,
          voiceUrl: voiceUrl, voiceDuration: voiceDuration,
        ),
      );

  Future<Map<String, dynamic>> fetchEta({required String incidentId, required double fromLatitude, required double fromLongitude, required String authorizationHeader}) async {
    final uri = Uri.parse('$baseUrl/api/eta').replace(queryParameters: {'incident_id': incidentId, 'from_lat': '$fromLatitude', 'from_lng': '$fromLongitude'});
    final response = await _client.get(uri, headers: _headers(authorizationHeader)).timeout(ApiClient.requestTimeout);
    return _decodeMap(response);
  }

  Future<Map<String, dynamic>> fetchIncidentPipeline({required String incidentId, String? authorizationHeader}) =>
      _getMap('/api/incidents/$incidentId/pipeline', authorizationHeader: authorizationHeader);

  Future<Map<String, dynamic>> acceptAssignment({required String incidentId, required String authorizationHeader}) =>
      _postMap('/api/incidents/$incidentId/accept', authorizationHeader: authorizationHeader);

  Future<Map<String, dynamic>> uploadMedia({
    required String kind, required String dataBase64, String? mimeType, String? fileName,
    double? trimStartS, double? trimEndS, int? rotationDeg, double? durationS, String? authorizationHeader,
  }) => _postMap(
        '/api/media/upload',
        authorizationHeader: authorizationHeader,
        timeout: const Duration(seconds: 40),
        body: {
          'kind': kind, 'data_base64': dataBase64,
          if (mimeType != null && mimeType.isNotEmpty) 'mime_type': mimeType,
          if (fileName != null && fileName.isNotEmpty) 'file_name': fileName,
          if (trimStartS != null) 'trim_start_s': trimStartS, if (trimEndS != null) 'trim_end_s': trimEndS,
          if (rotationDeg != null && rotationDeg != 0) 'rotation_deg': rotationDeg,
          if (durationS != null) 'duration_s': durationS,
        },
      );

  Future<Map<String, dynamic>> uploadMediaRaw({
    required String kind, required List<int> bytes, String? mimeType, String? fileName,
    double? trimStartS, double? trimEndS, int? rotationDeg, double? durationS, String? authorizationHeader,
  }) async {
    final qp = <String, String>{
      'kind': kind, if (mimeType != null && mimeType.isNotEmpty) 'mime_type': mimeType,
      if (fileName != null && fileName.isNotEmpty) 'file_name': fileName,
      if (trimStartS != null) 'trim_start_s': trimStartS.toStringAsFixed(2),
      if (trimEndS != null) 'trim_end_s': trimEndS.toStringAsFixed(2),
      if (rotationDeg != null && rotationDeg != 0) 'rotation_deg': '$rotationDeg',
      if (durationS != null) 'duration_s': durationS.toStringAsFixed(2),
    };
    final uri = Uri.parse('$baseUrl/api/media/upload-raw').replace(queryParameters: qp);
    final hdr = <String, String>{'Accept': 'application/json', 'Content-Type': 'application/octet-stream'};
    if (authorizationHeader != null && authorizationHeader.isNotEmpty) hdr['Authorization'] = authorizationHeader;
    final res = await _client.post(uri, headers: hdr, body: bytes).timeout(const Duration(seconds: 60));
    return _decodeMap(res);
  }
}
