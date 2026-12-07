import '../api/api_http_exception.dart';
import '../api_client.dart';
import '../app_error_logger.dart';
import '../config/startup_timeout.dart';
import 'auth_session_model.dart';
import 'session_storage_adapter.dart';

Future<AuthSession?> updateSessionProfile({
  required ApiClient api,
  required AuthSession? active,
  required Future<void> Function(AuthSession session) onPersist,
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
  if (active == null || active.accessToken.isEmpty) return null;
  final res = await api.updateProfile(
    authorizationHeader: active.authorizationHeader,
    displayName: displayName,
    bio: bio,
    phone: phone,
    linkedin: linkedin,
    instagram: instagram,
    facebook: facebook,
    avatarData: avatarData,
    profession: profession,
    interestText: interestText,
    surveyOfferOptIn: surveyOfferOptIn,
  );
  final userMap = Map<String, dynamic>.from(res['user'] as Map? ?? const {});
  final surveyMap = res['survey'] is Map ? Map<String, dynamic>.from(res['survey'] as Map) : null;
  final updated = active.copyWithUserMap(userMap, survey: surveyMap);
  await onPersist(updated);
  return updated;
}

Future<Map<String, dynamic>> submitSessionSurvey({
  required ApiClient api,
  required AuthSession? active,
  required Future<void> Function(AuthSession session) onPersist,
  required String profession,
  required String interestText,
  bool offerOptIn = true,
}) async {
  if (active == null || active.accessToken.isEmpty) {
    throw StateError('Sesi login aktif diperlukan untuk menyimpan survey.');
  }
  final res = await api.submitSurvey(
    authorizationHeader: active.authorizationHeader,
    profession: profession,
    interestText: interestText,
    offerOptIn: offerOptIn,
  );
  final userMap = Map<String, dynamic>.from(res['user'] as Map? ?? const {});
  final surveyMap = res['survey'] is Map ? Map<String, dynamic>.from(res['survey'] as Map) : <String, dynamic>{
    'profession': profession.trim(),
    'interest_text': interestText.trim(),
    'survey_completed': true,
    'offer_opt_in': offerOptIn,
  };
  await onPersist(active.copyWithUserMap(userMap, survey: surveyMap));
  return res;
}

Future<void> changeSessionPassword({
  required ApiClient api,
  required AuthSession? active,
  required Future<void> Function(AuthSession session) onPersist,
  required String currentPassword,
  required String newPassword,
}) async {
  if (active == null || active.accessToken.isEmpty) {
    throw StateError('Sesi login aktif diperlukan untuk mengganti password.');
  }
  final res = await api.changePassword(
    authorizationHeader: active.authorizationHeader,
    currentPassword: currentPassword,
    newPassword: newPassword,
  );
  final nextToken = res['access_token'] as String?;
  if (nextToken != null && nextToken.isNotEmpty) {
    final userMap = res['user'] is Map
        ? Map<String, dynamic>.from(res['user'] as Map)
        : <String, dynamic>{};
    final refreshed = AuthSession.fromApiPayload({
      'access_token': nextToken,
      'user': {...active.toMap()['user'] as Map<String, dynamic>, ...userMap},
    });
    await onPersist(refreshed);
  }
}

Future<void> signOutActiveSession({
  required ApiClient api,
  required AuthSession? active,
  required SessionStorageAdapter storage,
}) async {
  if (active != null && active.accessToken.isNotEmpty) {
    try {
      await runWithStartupTimeout(
        api.markPresenceOffline(explicitLogout: true, authorizationHeader: active.authorizationHeader),
        const Duration(seconds: 2),
      );
    } on ApiHttpException catch (e) {
      recordHandledError('AuthProfileOps.offline', e);
    } on Exception catch (e) {
      recordHandledError('AuthProfileOps.offline', e);
    }
    try {
      await runWithStartupTimeout(
        api.logout(authorizationHeader: active.authorizationHeader),
        const Duration(seconds: 2),
      );
    } on ApiHttpException catch (e) {
      recordHandledError('AuthProfileOps.logout', e);
    } on Exception catch (e) {
      recordHandledError('AuthProfileOps.logout', e);
    }
  }
  await storage.deleteRaw();
}
