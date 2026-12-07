// REST client boundary for Commencys mobile reporter & volunteer surfaces.
import 'dart:convert';
import 'package:http/http.dart' as http;

import 'app_config.dart';
import 'api/api_http_exception.dart';
import 'api/api_incident_payloads.dart';

part 'api/api_admin_user_endpoints.dart';
part 'api/api_auth_endpoints.dart';
part 'api/api_auth_password_endpoints.dart';
part 'api/calls/api_call_endpoints.dart';
part 'api/api_incident_endpoints.dart';
part 'api/api_moderation_endpoints.dart';
part 'api/api_presence_endpoints.dart';
part 'api/api_privacy_endpoints.dart';
part 'api/api_profile_endpoints.dart';
part 'api/api_routing_endpoints.dart';
part 'api/api_survey_endpoints.dart';
part 'api/api_wilayah_endpoints.dart';
part 'api/api_workflow_endpoints.dart';

class ApiClient {
  static const requestTimeout = Duration(seconds: 10);

  final String? _baseUrlOverride;
  final http.Client _client;
  void Function(String authorizationHeader)? onSessionUnauthorized;

  ApiClient({String? baseUrl, http.Client? client, this.onSessionUnauthorized})
      : _baseUrlOverride = baseUrl,
        _client = client ?? http.Client();

  String get baseUrl => _baseUrlOverride ?? AppConfig.baseUrl;

  Future<Map<String, dynamic>> _getMap(String path, {String? authorizationHeader}) async {
    final response = await _client
        .get(Uri.parse('$baseUrl$path'), headers: _headers(authorizationHeader))
        .timeout(requestTimeout);
    return _decodeMap(response, path: path, authHeader: authorizationHeader);
  }

  Future<List<Map<String, dynamic>>> _getList(String path, {String? authorizationHeader}) async {
    final response = await _client
        .get(Uri.parse('$baseUrl$path'), headers: _headers(authorizationHeader))
        .timeout(requestTimeout);
    return _decodeList(response, path: path, authHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> _postMap(
    String path, {
    String? authorizationHeader,
    Map<String, String>? extraHeaders,
    Map<String, dynamic>? body,
    Duration? timeout,
  }) async {
    final headers = {
      ..._headers(authorizationHeader),
      if (extraHeaders != null) ...extraHeaders,
    };
    final response = await _client
        .post(
          Uri.parse('$baseUrl$path'),
          headers: headers,
          body: body == null ? null : jsonEncode(body),
        )
        .timeout(timeout ?? requestTimeout);
    return _decodeMap(response, path: path, authHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> _patchMap(
    String path, {
    String? authorizationHeader,
    Map<String, dynamic>? body,
  }) async {
    final response = await _client
        .patch(
          Uri.parse('$baseUrl$path'),
          headers: _headers(authorizationHeader),
          body: body == null ? null : jsonEncode(body),
        )
        .timeout(requestTimeout);
    return _decodeMap(response, path: path, authHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> _deleteMap(
    String path, {
    String? authorizationHeader,
  }) async {
    final response = await _client
        .delete(Uri.parse('$baseUrl$path'), headers: _headers(authorizationHeader))
        .timeout(requestTimeout);
    return _decodeMap(response, path: path, authHeader: authorizationHeader, isDelete: true);
  }

  void dispose() => _client.close();

  Map<String, String> _headers(String? authorization) => {
        'Content-Type': 'application/json',
        'X-Device-Tz-Offset': '${DateTime.now().timeZoneOffset.inMinutes}',
        if (authorization != null && authorization.isNotEmpty)
          'Authorization': authorization,
      };

  Map<String, dynamic> _decodeMap(http.Response response, {String? path, String? authHeader, bool isDelete = false}) {
    _ensureSuccess(response, path: path, authHeader: authHeader, isDelete: isDelete);
    final decoded = jsonDecode(response.body);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw const FormatException('Expected JSON map response');
  }

  List<Map<String, dynamic>> _decodeList(http.Response response, {String? path, String? authHeader}) {
    _ensureSuccess(response, path: path, authHeader: authHeader);
    final decoded = jsonDecode(response.body);
    if (decoded is List) {
      return decoded
          .whereType<Map<dynamic, dynamic>>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
    if (decoded is Map) {
      final nested = decoded['incidents'] ?? decoded['items'] ?? decoded['data'];
      if (nested is List) {
        return nested
            .whereType<Map<dynamic, dynamic>>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList();
      }
      if (decoded.isEmpty) return const [];
    }
    throw const FormatException('Expected JSON list response');
  }

  void _ensureSuccess(http.Response response, {String? path, String? authHeader, bool isDelete = false}) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    if (response.statusCode == 401 && onSessionUnauthorized != null) {
      final req = response.request;
      final auth = authHeader ?? req?.headers['Authorization'] ?? req?.headers['authorization'];
      final reqPath = path ?? req?.url.path ?? '';
      final deletingMe = (isDelete || req?.method == 'DELETE') && (reqPath == '/api/auth/me' || reqPath == '/api/users/me');
      final isCredCheck = reqPath.contains('/change-password') || reqPath.contains('/verify-current') ||
          reqPath.endsWith('/login') || deletingMe;
      if (!isCredCheck && auth != null && auth.isNotEmpty) onSessionUnauthorized!(auth);
    }
    throw ApiHttpException(statusCode: response.statusCode, responseBody: response.body);
  }
}
