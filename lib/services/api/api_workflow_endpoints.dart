part of '../api_client.dart';

extension ApiWorkflowEndpoints on ApiClient {
  Future<Map<String, dynamic>> rejectAssignment({
    required String incidentId,
    required String authorizationHeader,
    String? note,
  }) {
    return _postMap(
      '/api/incidents/$incidentId/reject',
      authorizationHeader: authorizationHeader,
      body: (note != null && note.isNotEmpty) ? {'note': note} : null,
    );
  }

  Future<Map<String, dynamic>> abandonAssignment({
    required String incidentId,
    required String authorizationHeader,
    String? note,
  }) {
    return _postMap(
      '/api/incidents/$incidentId/abandon',
      authorizationHeader: authorizationHeader,
      body: (note != null && note.isNotEmpty) ? {'note': note} : null,
    );
  }

  Future<Map<String, dynamic>> resolveIncident({
    required String incidentId,
    required String authorizationHeader,
    String? note,
  }) {
    return _postMap(
      '/api/incidents/$incidentId/resolve',
      authorizationHeader: authorizationHeader,
      body: (note != null && note.isNotEmpty) ? {'note': note} : null,
    );
  }

  Future<Map<String, dynamic>> cancelIncident({
    required String incidentId,
    required String authorizationHeader,
    String? note,
  }) {
    return _postMap(
      '/api/incidents/$incidentId/cancel',
      authorizationHeader: authorizationHeader,
      body: (note != null && note.isNotEmpty) ? {'note': note} : null,
    );
  }

  Future<List<Map<String, dynamic>>> fetchVolunteerTasks({
    required String authorizationHeader,
    bool includeBroadcast = true,
    double? fromLat,
    double? fromLng,
  }) {
    final query = <String, String>{
      'include_broadcast': '$includeBroadcast',
      if (fromLat != null) 'from_lat': '$fromLat',
      if (fromLng != null) 'from_lng': '$fromLng',
    };
    final path = Uri(path: '/api/volunteer/tasks', queryParameters: query).toString();
    return _getList(
      path,
      authorizationHeader: authorizationHeader,
    );
  }

  Future<Map<String, dynamic>> fetchHealth() {
    return _getMap('/health');
  }

  Future<Map<String, dynamic>> fetchHealthDatabase() {
    return _getMap('/health/database');
  }
}
