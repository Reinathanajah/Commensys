part of '../api_client.dart';

extension ApiAuthEndpoints on ApiClient {
  Future<Map<String, dynamic>> login({
    required String usernameOrEmail,
    required String password,
    String? phone,
    bool requireOtp = false,
    String? otpChannel,
  }) {
    return _postMap(
      '/api/auth/login',
      body: {
        'username_or_email': usernameOrEmail,
        'password': password,
        if (phone != null && phone.isNotEmpty) 'phone': phone,
        if (requireOtp) 'require_otp': true,
        if (otpChannel != null && otpChannel.isNotEmpty) 'otp_channel': otpChannel,
      },
    );
  }

  Future<Map<String, dynamic>> requestOtp({
    required String identifier,
    String purpose = 'auto',
  }) {
    return _postMap(
      '/api/auth/request-otp',
      body: {
        'identifier': identifier,
        'purpose': purpose,
      },
    );
  }

  Future<Map<String, dynamic>> register({
    required String username,
    required String phone,
    required String email,
    required String password,
    bool? acceptedPrivacyTerms,
    String? privacyPolicyVersion,
    String? termsVersion,
  }) {
    final body = <String, dynamic>{
      'username': username,
      'phone': phone,
      'email': email,
      'password': password,
    };
    if (acceptedPrivacyTerms != null) body['accepted_privacy_terms'] = acceptedPrivacyTerms;
    if (privacyPolicyVersion != null && privacyPolicyVersion.isNotEmpty) {
      body['privacy_policy_version'] = privacyPolicyVersion;
    }
    if (termsVersion != null && termsVersion.isNotEmpty) {
      body['terms_version'] = termsVersion;
    }
    return _postMap(
      '/api/auth/register',
      body: body,
    );
  }

  Future<Map<String, dynamic>> verifyOtp({
    required String identifier,
    required String otpCode,
  }) {
    return _postMap(
      '/api/auth/verify-otp',
      body: {'identifier': identifier, 'otp_code': otpCode},
    );
  }

  Future<Map<String, dynamic>> fetchCurrentUser({
    required String authorizationHeader,
  }) {
    return _getMap('/api/auth/me', authorizationHeader: authorizationHeader);
  }

  Future<Map<String, dynamic>> logout({
    required String authorizationHeader,
  }) {
    return _postMap('/api/auth/logout', authorizationHeader: authorizationHeader);
  }
}
