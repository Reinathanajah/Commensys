import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api_client.dart';
import 'auth_profile_ops.dart';
import 'auth_session_model.dart';
import 'session_storage_adapter.dart';
import 'session_token_validator.dart';

class AuthSessionService {
  final ApiClient api;
  final SessionStorageAdapter _storage;
  final ValueNotifier<AuthSession?> sessionNotifier = ValueNotifier<AuthSession?>(null);
  final ValueNotifier<bool> changePasswordFlow = ValueNotifier<bool>(false);
  bool hasRouteGate = false;
  AuthEntryOrigin _pendingOtpOrigin = AuthEntryOrigin.none;
  AuthEntryOrigin _lastEntryOrigin = AuthEntryOrigin.none;

  AuthSessionService({required this.api, FlutterSecureStorage? storage, bool inMemoryOnly = false})
    : _storage = SessionStorageAdapter(storage: storage, inMemoryOnly: inMemoryOnly) {
    api.onSessionUnauthorized = _handleUnauthorizedHeader;
  }

  AuthSession? get currentSession => sessionNotifier.value;
  AuthEntryOrigin get pendingEntryOrigin => _lastEntryOrigin;
  ValueListenable<AuthSession?> get sessionListenable => sessionNotifier;
  ValueListenable<bool> get changePasswordFlowListenable => changePasswordFlow;
  bool get isAuthenticated => sessionNotifier.value != null && sessionNotifier.value!.accessToken.isNotEmpty;

  void beginInAppChangePassword() => changePasswordFlow.value = true;
  void exitInAppChangePassword() => changePasswordFlow.value = false;
  void _resetTransientFlags() { _pendingOtpOrigin = AuthEntryOrigin.none; _lastEntryOrigin = AuthEntryOrigin.none; changePasswordFlow.value = false; }

  void _handleUnauthorizedHeader(String rejectedAuthHeader) {
    final active = sessionNotifier.value;
    if (active != null && active.accessToken.isNotEmpty && active.authorizationHeader == rejectedAuthHeader) {
      unawaited(clearInvalidatedSession());
    }
  }

  Future<void> clearInvalidatedSession() async {
    _resetTransientFlags();
    sessionNotifier.value = null;
    await _storage.deleteRaw();
  }

  Future<void> clearLocalSessionAfterPasswordChange() => clearInvalidatedSession();

  AuthEntryOrigin consumeAuthEntryOrigin() { final o = _lastEntryOrigin; _lastEntryOrigin = AuthEntryOrigin.none; return o; }

  Future<AuthSession?> restoreSession({bool skipRemoteVerify = false, Uri? webUriOverride}) async {
    final local = await restoreAndValidateStoredSession(api: api, storage: _storage, skipRemoteVerify: true, webUriOverride: webUriOverride);
    _resetTransientFlags();
    sessionNotifier.value = local;
    if (local == null || skipRemoteVerify) return local;
    final verified = await restoreAndValidateStoredSession(api: api, storage: _storage, skipRemoteVerify: false, webUriOverride: webUriOverride);
    if (sessionNotifier.value == null || sessionNotifier.value?.accessToken == local.accessToken) {
      sessionNotifier.value = verified;
    }
    return sessionNotifier.value;
  }

  Future<Map<String, dynamic>> signInRaw({
    required String username, required String password, String? phone, bool requireOtp = false, String? otpChannel,
  }) async {
    final response = await api.login(
      usernameOrEmail: username.trim(), password: password,
      phone: phone?.trim().isEmpty == true ? null : phone?.trim(), requireOtp: requireOtp, otpChannel: otpChannel,
    );
    if (response['otp_required'] == true) {
      _pendingOtpOrigin = AuthEntryOrigin.login;
      return response;
    }
    _pendingOtpOrigin = AuthEntryOrigin.none;
    _lastEntryOrigin = AuthEntryOrigin.login;
    changePasswordFlow.value = false;
    await _persistSession(AuthSession.fromApiPayload(response));
    return response;
  }

  Future<AuthSession> signIn({required String username, required String password, String? phone}) async {
    final res = await signInRaw(username: username, password: password, phone: phone);
    return AuthSession.fromApiPayload(res);
  }

  Future<Map<String, dynamic>> requestOtp({required String identifier, String purpose = 'auto'}) =>
      api.requestOtp(identifier: identifier.trim(), purpose: purpose);

  Future<Map<String, dynamic>> register({
    required String username,
    required String phone,
    required String email,
    required String password,
    bool? acceptedPrivacyTerms,
    String? privacyPolicyVersion,
    String? termsVersion,
  }) async {
    _pendingOtpOrigin = AuthEntryOrigin.register;
    return api.register(
      username: username.trim(),
      phone: phone.trim(),
      email: email.trim(),
      password: password,
      acceptedPrivacyTerms: acceptedPrivacyTerms,
      privacyPolicyVersion: privacyPolicyVersion,
      termsVersion: termsVersion,
    );
  }

  Future<AuthSession> verifyOtp({required String identifier, required String otpCode}) async {
    final res = await api.verifyOtp(identifier: identifier.trim(), otpCode: otpCode.trim());
    final origin = _pendingOtpOrigin == AuthEntryOrigin.none ? AuthEntryOrigin.login : _pendingOtpOrigin;
    _pendingOtpOrigin = AuthEntryOrigin.none;
    _lastEntryOrigin = origin;
    changePasswordFlow.value = false;
    final session = AuthSession.fromApiPayload(res);
    await _persistSession(session);
    return session;
  }

  Future<void> signOut() async {
    final previous = sessionNotifier.value;
    _resetTransientFlags();
    sessionNotifier.value = null;
    await _storage.deleteRaw();
    await signOutActiveSession(api: api, active: previous, storage: _storage);
  }

  Future<AuthSession?> updateProfile({
    String? displayName, String? bio, String? phone, String? linkedin, String? instagram, String? facebook,
    String? avatarData, String? profession, String? interestText, bool? surveyOfferOptIn,
  }) => updateSessionProfile(
    api: api, active: sessionNotifier.value, onPersist: _persistSession,
    displayName: displayName, bio: bio, phone: phone, linkedin: linkedin, instagram: instagram, facebook: facebook,
    avatarData: avatarData, profession: profession, interestText: interestText, surveyOfferOptIn: surveyOfferOptIn,
  );

  Future<Map<String, dynamic>> submitSurvey({required String profession, required String interestText, bool offerOptIn = true}) =>
      submitSessionSurvey(api: api, active: sessionNotifier.value, onPersist: _persistSession, profession: profession, interestText: interestText, offerOptIn: offerOptIn);

  Future<void> changePassword({required String currentPassword, required String newPassword}) =>
      changeSessionPassword(api: api, active: sessionNotifier.value, onPersist: _persistSession, currentPassword: currentPassword, newPassword: newPassword);

  Future<void> deleteOwnAccount({String? password, bool confirmed = false}) async {
    final active = sessionNotifier.value;
    if (active == null || active.accessToken.isEmpty) return;
    await api.deleteAccount(authorizationHeader: active.authorizationHeader, password: password, confirmed: confirmed);
    await clearInvalidatedSession();
  }

  Future<Map<String, dynamic>> fetchLegalCurrent() async {
    return await api.fetchLegalCurrent();
  }

  Future<Map<String, dynamic>> exportMyData() async {
    final active = sessionNotifier.value;
    if (active == null || active.accessToken.isEmpty) throw Exception('Not authenticated');
    return await api.exportMyData(authorizationHeader: active.authorizationHeader);
  }

  Future<Map<String, dynamic>> requestTriageAppeal(String incidentId, String reason) async {
    final active = sessionNotifier.value;
    if (active == null || active.accessToken.isEmpty) throw Exception('Not authenticated');
    return await api.requestTriageAppeal(
      incidentId: incidentId,
      reason: reason,
      authorizationHeader: active.authorizationHeader,
    );
  }

  Future<void> _persistSession(AuthSession s) async { sessionNotifier.value = s; await _storage.writeRaw(jsonEncode(s.toMap())); }
  void dispose() { changePasswordFlow.dispose(); sessionNotifier.dispose(); }
}
