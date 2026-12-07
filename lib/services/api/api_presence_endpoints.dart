part of '../api_client.dart';

extension ApiPresenceEndpoints on ApiClient {
  Future<Map<String, dynamic>> updatePresenceLocation({
    required double latitude,
    required double longitude,
    required String locationSource,
    double? accuracyM,
    double? heading,
    double? speedMps,
    String? incidentId,
    String clientSurface = 'flutter_app',
    String? deviceId,
    String? devicePlatform,
    required String authorizationHeader,
  }) {
    return _postMap(
      '/api/presence/location',
      authorizationHeader: authorizationHeader,
      body: {
        'latitude': latitude,
        'longitude': longitude,
        'location_source': locationSource,
        'client_surface': clientSurface,
        if (deviceId != null && deviceId.isNotEmpty) 'device_id': deviceId,
        if (devicePlatform != null && devicePlatform.isNotEmpty) 'device_platform': devicePlatform,
        if (accuracyM != null) 'accuracy_m': accuracyM,
        if (heading != null) 'heading': heading,
        if (speedMps != null) 'speed_mps': speedMps,
        if (incidentId != null && incidentId.isNotEmpty) 'incident_id': incidentId,
      },
    );
  }

  Future<Map<String, dynamic>> sendPresenceHeartbeat({
    String clientSurface = 'flutter_app',
    String? deviceId,
    String? devicePlatform,
    double? latitude,
    double? longitude,
    String locationSource = 'network',
    double? accuracyM,
    String? incidentId,
    required String authorizationHeader,
  }) {
    return _postMap(
      '/api/presence/heartbeat',
      authorizationHeader: authorizationHeader,
      body: {
        'client_surface': clientSurface,
        'location_source': locationSource,
        if (deviceId != null && deviceId.isNotEmpty) 'device_id': deviceId,
        if (devicePlatform != null && devicePlatform.isNotEmpty) 'device_platform': devicePlatform,
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        if (accuracyM != null) 'accuracy_m': accuracyM,
        if (incidentId != null && incidentId.isNotEmpty) 'incident_id': incidentId,
      },
    );
  }

  Future<Map<String, dynamic>> markPresenceOffline({
    String? clientSurface,
    String? deviceId,
    bool explicitLogout = false,
    required String authorizationHeader,
  }) {
    return _postMap(
      '/api/presence/offline',
      authorizationHeader: authorizationHeader,
      body: {
        if (clientSurface != null && clientSurface.isNotEmpty) 'client_surface': clientSurface,
        if (deviceId != null && deviceId.isNotEmpty) 'device_id': deviceId,
        if (explicitLogout) 'explicit_logout': true,
      },
    );
  }

  Future<List<Map<String, dynamic>>> fetchActiveUsers({
    required String authorizationHeader,
  }) {
    return _getList(
      '/api/presence/users',
      authorizationHeader: authorizationHeader,
    );
  }
}
