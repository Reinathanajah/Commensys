part of '../api_client.dart';

extension ApiSurveyEndpoints on ApiClient {
  Future<Map<String, dynamic>> fetchSurveyStatus({
    required String authorizationHeader,
  }) => _getMap('/api/auth/survey', authorizationHeader: authorizationHeader);

  Future<Map<String, dynamic>> submitSurvey({
    required String authorizationHeader,
    required String profession,
    required String interestText,
    bool offerOptIn = true,
  }) async {
    final res = await _client
        .put(
          Uri.parse('$baseUrl/api/auth/survey'),
          headers: _headers(authorizationHeader),
          body: jsonEncode({
            'profession': profession.trim(),
            'interest_text': interestText.trim(),
            'offer_opt_in': offerOptIn,
          }),
        )
        .timeout(ApiClient.requestTimeout);
    return _decodeMap(res);
  }

  Future<Map<String, dynamic>> previewSurveyMatching({
    required String authorizationHeader,
    required String profession,
    required String interestText,
    String? sampleTitle,
    String? sampleDescription,
  }) => _postMap(
    '/api/auth/survey/preview',
    authorizationHeader: authorizationHeader,
    body: {
      'profession': profession.trim(),
      'interest_text': interestText.trim(),
      if (sampleTitle != null) 'sample_title': sampleTitle.trim(),
      if (sampleDescription != null) 'sample_description': sampleDescription.trim(),
    },
  );

  Future<Map<String, dynamic>> fetchRecommendedResponders({
    required String authorizationHeader,
    required String incidentId,
  }) => _getMap(
    '/api/incidents/$incidentId/recommended-responders',
    authorizationHeader: authorizationHeader,
  );

  Future<Map<String, dynamic>> fetchPersonalizedNotifications({
    required String authorizationHeader,
    bool recommendedOnly = false,
    double? fromLatitude,
    double? fromLongitude,
    String? sinceVer,
  }) {
    final params = <String, String>{
      if (recommendedOnly) 'recommended_only': 'true',
      if (fromLatitude != null && fromLongitude != null) ...{
        'from_lat': '$fromLatitude',
        'from_lng': '$fromLongitude',
      },
      if (sinceVer != null && sinceVer.trim().isNotEmpty) 'since_ver': sinceVer.trim(),
    };
    final path = params.isEmpty
        ? '/api/notifications'
        : Uri(path: '/api/notifications', queryParameters: params).toString();
    return _getMap(path, authorizationHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> markNotificationsSeen({
    required String authorizationHeader,
    String? ver,
  }) => _postMap(
    '/api/notifications/seen',
    authorizationHeader: authorizationHeader,
    body: {
      if (ver != null && ver.trim().isNotEmpty) 'ver': ver.trim(),
    },
  );
}
