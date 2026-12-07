part of '../api_client.dart';

extension ApiRoutingEndpoints on ApiClient {
  Future<Map<String, dynamic>> fetchRoutes({
    required double fromLat,
    required double fromLng,
    double? toLat,
    double? toLng,
    String? incidentId,
    String? profile,
    bool alternatives = true,
    String? authorizationHeader,
  }) {
    final query = <String, String>{
      'from_lat': '$fromLat',
      'from_lng': '$fromLng',
      'alternatives': '$alternatives',
      if (toLat != null) 'to_lat': '$toLat',
      if (toLng != null) 'to_lng': '$toLng',
      if (incidentId != null && incidentId.isNotEmpty) 'incident_id': incidentId,
      if (profile != null && profile.isNotEmpty) 'profile': profile,
    };
    return _getMap(
      Uri(path: '/api/routes', queryParameters: query).toString(),
      authorizationHeader: authorizationHeader,
    );
  }

  Future<Map<String, dynamic>> fetchVolunteerRoutePreview({
    required String incidentId,
    required double fromLat,
    required double fromLng,
    String? profile,
    required String authorizationHeader,
  }) {
    final query = <String, String>{
      'from_lat': '$fromLat',
      'from_lng': '$fromLng',
      if (profile != null && profile.isNotEmpty) 'profile': profile,
    };
    return _getMap(
      Uri(path: '/api/volunteer/tasks/$incidentId/route-preview', queryParameters: query).toString(),
      authorizationHeader: authorizationHeader,
    );
  }

  Future<Map<String, dynamic>> fetchResponderLocation({
    required String incidentId,
    String? authorizationHeader,
  }) {
    return _getMap(
      '/api/incidents/$incidentId/responder-location',
      authorizationHeader: authorizationHeader,
    );
  }

  Future<Map<String, dynamic>> reverseGeocode({
    required double lat,
    required double lng,
    String? authorizationHeader,
  }) {
    final path = Uri(path: '/api/geo/reverse', queryParameters: {'lat': '$lat', 'lng': '$lng'}).toString();
    return _getMap(path, authorizationHeader: authorizationHeader);
  }

  Future<List<Map<String, dynamic>>> searchGeoLocations({
    required String query,
    int limit = 6,
    String? authorizationHeader,
  }) async {
    final path = Uri(path: '/api/geo/search', queryParameters: {'q': query, 'limit': '$limit'}).toString();
    final map = await _getMap(path, authorizationHeader: authorizationHeader);
    final raw = map['results'];
    if (raw is List) {
      return raw.whereType<Map<dynamic, dynamic>>().map((m) => Map<String, dynamic>.from(m)).toList();
    }
    return const [];
  }
}
