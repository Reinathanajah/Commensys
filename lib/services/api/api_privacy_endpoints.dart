part of '../api_client.dart';

extension ApiPrivacyEndpoints on ApiClient {
  Future<Map<String, dynamic>> fetchLegalCurrent() {
    return _getMap('/api/legal/current');
  }

  Future<Map<String, dynamic>> exportMyData({
    required String authorizationHeader,
  }) {
    return _getMap(
      '/api/auth/me/export',
      authorizationHeader: authorizationHeader,
    );
  }

  Future<Map<String, dynamic>> requestTriageAppeal({
    required String incidentId,
    required String reason,
    required String authorizationHeader,
  }) {
    final encodedId = Uri.encodeComponent(incidentId);
    return _postMap(
      '/api/incidents/$encodedId/triage-appeal',
      authorizationHeader: authorizationHeader,
      body: {'reason': reason.trim()},
    );
  }
}

