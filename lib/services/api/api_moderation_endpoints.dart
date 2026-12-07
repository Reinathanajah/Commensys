part of '../api_client.dart';

extension ApiModerationEndpoints on ApiClient {
  Future<Map<String, dynamic>> submitAccountReport({
    required String targetIdentifier,
    required String reason,
    String? targetUserId,
    String? incidentId,
    required String authorizationHeader,
  }) {
    return _postMap(
      '/api/reported-accounts',
      authorizationHeader: authorizationHeader,
      body: {
        'target_identifier': targetIdentifier.trim(),
        'reason': reason.trim(),
        if (targetUserId != null && targetUserId.trim().isNotEmpty)
          'target_user_id': targetUserId.trim(),
        if (incidentId != null && incidentId.trim().isNotEmpty)
          'incident_id': incidentId.trim(),
      },
    );
  }

  Future<List<Map<String, dynamic>>> fetchMyAccountReports({
    required String authorizationHeader,
  }) {
    return _getList(
      '/api/reported-accounts/mine',
      authorizationHeader: authorizationHeader,
    );
  }
}
