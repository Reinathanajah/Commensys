part of '../api_client.dart';

extension ApiProfileEndpoints on ApiClient {
  Future<Map<String, dynamic>> updateProfile({
    required String authorizationHeader,
    String? displayName,
    String? bio,
    String? phone,
    String? linkedin,
    String? instagram,
    String? facebook,
    String? avatarData,
    String? profession,
    String? interestText,
    bool? surveyOfferOptIn,
  }) async {
    final body = <String, dynamic>{
      if (displayName != null) 'display_name': displayName,
      if (bio != null) 'bio': bio,
      if (phone != null) 'phone': phone,
      if (linkedin != null) 'linkedin': linkedin,
      if (instagram != null) 'instagram': instagram,
      if (facebook != null) 'facebook': facebook,
      if (avatarData != null) 'avatar_data': avatarData,
      if (profession != null) 'profession': profession,
      if (interestText != null) 'interest_text': interestText,
      if (surveyOfferOptIn != null) 'survey_offer_opt_in': surveyOfferOptIn,
    };
    final response = await _client
        .patch(
          Uri.parse('$baseUrl/api/auth/me'),
          headers: _headers(authorizationHeader),
          body: jsonEncode(body),
        )
        .timeout(ApiClient.requestTimeout);
    return _decodeMap(response);
  }

  Future<Map<String, dynamic>> changePassword({
    required String authorizationHeader,
    required String currentPassword,
    required String newPassword,
  }) => _postMap(
        '/api/auth/change-password',
        authorizationHeader: authorizationHeader,
        body: {'current_password': currentPassword, 'new_password': newPassword},
      );

  Future<Map<String, dynamic>> deleteAccount({
    required String authorizationHeader,
    String? password,
    bool confirmed = false,
  }) async {
    final body = <String, dynamic>{
      if (password != null && password.isNotEmpty) 'password': password,
      if (confirmed) 'confirmed': true,
    };
    final request = http.Request('DELETE', Uri.parse('$baseUrl/api/auth/me'))
      ..headers.addAll(_headers(authorizationHeader))
      ..body = jsonEncode(body);
    final streamed = await _client.send(request).timeout(ApiClient.requestTimeout);
    final response = await http.Response.fromStream(streamed);
    return _decodeMap(response);
  }

  Future<List<Map<String, dynamic>>> fetchUsersDirectory({required String authorizationHeader}) =>
      _getList('/api/users/directory', authorizationHeader: authorizationHeader);

  Future<Map<String, dynamic>> fetchCalendarHistory({
    required String authorizationHeader,
    int days = 366,
    int? tzOffsetMinutes,
  }) {
    final tz = tzOffsetMinutes ?? DateTime.now().timeZoneOffset.inMinutes;
    final path = Uri(
      path: '/api/auth/me/calendar',
      queryParameters: {'days': '$days', 'tz_offset_minutes': '$tz'},
    ).toString();
    return _getMap(path, authorizationHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> fetchUserStats({
    required String authorizationHeader,
    int? tzOffsetMinutes,
  }) {
    final tz = tzOffsetMinutes ?? DateTime.now().timeZoneOffset.inMinutes;
    final path = Uri(
      path: '/api/auth/me/stats',
      queryParameters: {'tz_offset_minutes': '$tz'},
    ).toString();
    return _getMap(path, authorizationHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> syncDeviceTimezone({
    required String authorizationHeader, int? tzOffsetMinutes, String? tzName,
  }) async {
    final now = DateTime.now();
    final res = await _client.put(
      Uri.parse('$baseUrl/api/auth/me/timezone'),
      headers: _headers(authorizationHeader),
      body: jsonEncode({'tz_offset_minutes': tzOffsetMinutes ?? now.timeZoneOffset.inMinutes, 'tz_name': tzName ?? now.timeZoneName}),
    ).timeout(ApiClient.requestTimeout);
    return _decodeMap(res, path: '/api/auth/me/timezone', authHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> fetchIncidentReporterProfile({required String ticketId, required String authorizationHeader}) =>
      _getMap('/api/incidents/${Uri.encodeComponent(ticketId)}/reporter-profile', authorizationHeader: authorizationHeader);

  Future<Map<String, dynamic>> fetchUserRelations({required String authorizationHeader}) =>
      _getMap('/api/users/relations', authorizationHeader: authorizationHeader);

  Future<Map<String, dynamic>> setUserEventMute({
    required String targetUserId, required bool mute, required String authorizationHeader,
  }) {
    final path = '/api/users/${Uri.encodeComponent(targetUserId)}/mute';
    return mute ? _postMap(path, authorizationHeader: authorizationHeader) : _deleteMap(path, authorizationHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> setUserCallBlock({
    required String targetUserId, required bool block, required String authorizationHeader,
  }) {
    final path = '/api/users/${Uri.encodeComponent(targetUserId)}/block';
    return block ? _postMap(path, authorizationHeader: authorizationHeader) : _deleteMap(path, authorizationHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> setEventCallBlock({
    required String eventId, required String targetUserId, required bool block, required String authorizationHeader,
  }) {
    final path = '/api/events/${Uri.encodeComponent(eventId)}/calls/block/${Uri.encodeComponent(targetUserId)}';
    return block ? _postMap(path, authorizationHeader: authorizationHeader) : _deleteMap(path, authorizationHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> recordUserEncounter({
    required String targetUserId, required String eventId, String source = 'profile_view', required String authorizationHeader,
  }) => _postMap(
        '/api/users/encounters/record',
        authorizationHeader: authorizationHeader,
        body: {'target_user_id': targetUserId, 'event_id': eventId, 'source': source},
      );

  Future<Map<String, dynamic>> fetchEncounteredUsers({
    String query = '', required String authorizationHeader,
  }) {
    final trimmed = query.trim();
    final path = trimmed.isEmpty
        ? '/api/users/encounters'
        : Uri(path: '/api/users/encounters', queryParameters: {'q': trimmed}).toString();
    return _getMap(path, authorizationHeader: authorizationHeader);
  }
}
