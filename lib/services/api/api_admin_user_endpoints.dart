part of '../api_client.dart';

extension ApiAdminUserEndpoints on ApiClient {
  Future<List<Map<String, dynamic>>> fetchDummyUsers({
    required String authorizationHeader,
    String? role,
  }) {
    final query = <String, String>{
      if (role != null && role.isNotEmpty) 'role': role,
    };
    final path = Uri(
      path: '/api/admin/dummy-users',
      queryParameters: query.isEmpty ? null : query,
    ).toString();
    return _getList(path, authorizationHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> createDummyUser({
    required String authorizationHeader,
    required String username,
    required String password,
    String role = 'volunteer',
    String? displayName,
    double? initialLat,
    double? initialLng,
  }) {
    return _postMap(
      '/api/admin/dummy-users',
      authorizationHeader: authorizationHeader,
      body: {
        'username': username,
        'password': password,
        'role': role,
        if (displayName != null) 'display_name': displayName,
        if (initialLat != null) 'initial_lat': initialLat,
        if (initialLng != null) 'initial_lng': initialLng,
      },
    );
  }

  Future<Map<String, dynamic>> updateDummyUser({
    required String authorizationHeader,
    required String userId,
    String? displayName,
    String? role,
    String? password,
    double? initialLat,
    double? initialLng,
  }) {
    return _patchMap(
      '/api/admin/dummy-users/$userId',
      authorizationHeader: authorizationHeader,
      body: {
        if (displayName != null) 'display_name': displayName,
        if (role != null) 'role': role,
        if (password != null) 'password': password,
        if (initialLat != null) 'initial_lat': initialLat,
        if (initialLng != null) 'initial_lng': initialLng,
      },
    );
  }

  Future<Map<String, dynamic>> deleteDummyUser({
    required String authorizationHeader,
    required String userId,
  }) {
    return _deleteMap(
      '/api/admin/dummy-users/$userId',
      authorizationHeader: authorizationHeader,
    );
  }
}
