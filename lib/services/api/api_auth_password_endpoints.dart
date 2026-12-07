part of '../api_client.dart';

extension ApiAuthPasswordEndpoints on ApiClient {
  Future<Map<String, dynamic>> fetchEmailStatus() => _getMap('/api/auth/email-status');

  Future<Map<String, dynamic>> requestPasswordReset({
    required String email,
    String? clientOrigin,
  }) {
    final cleanOrigin = clientOrigin?.trim() ?? '';
    return _postMap(
      '/api/auth/password/reset-request',
      body: {
        'email': email.trim(),
        if (cleanOrigin.isNotEmpty) 'client_origin': cleanOrigin,
      },
    );
  }

  Future<Map<String, dynamic>> validatePasswordResetToken({
    required String token,
  }) {
    final encoded = Uri.encodeQueryComponent(token.trim());
    return _getMap('/api/auth/password/validate-token?token=$encoded');
  }

  Future<Map<String, dynamic>> fetchPasswordResetStatus({
    required String email,
  }) {
    final encoded = Uri.encodeQueryComponent(email.trim());
    return _getMap('/api/auth/password/reset-status?email=$encoded');
  }

  Future<Map<String, dynamic>> verifyPasswordResetOtp({
    required String identifier,
    required String otpCode,
  }) {
    return _postMap(
      '/api/auth/password/verify-otp',
      body: {'identifier': identifier.trim(), 'otp_code': otpCode.trim()},
    );
  }

  Future<Map<String, dynamic>> verifyCurrentPassword({
    required String authorizationHeader,
    required String currentPassword,
  }) {
    return _postMap(
      '/api/auth/password/verify-current',
      authorizationHeader: authorizationHeader,
      body: {'current_password': currentPassword},
    );
  }

  Future<Map<String, dynamic>> confirmPasswordReset({
    required String token,
    required String newPassword,
  }) {
    return _postMap(
      '/api/auth/password/reset',
      body: {'token': token.trim(), 'new_password': newPassword},
    );
  }
}
