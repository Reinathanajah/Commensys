import '../../screens/auth/auth_input_security.dart';
import '../../screens/survey/survey_validation_helper.dart';
import '../../services/api/api_http_exception.dart';
import '../../services/api_client.dart';
import '../../services/app_error_logger.dart';
import '../../services/auth_session_service.dart';
import '../../services/profile_validation.dart';
import '../../services/social/social_link_validation.dart';

/// Stateless validation and API mutation helpers for Profile & Settings actions.
class ProfileSettingsActions {
  static String? _validateSurveyProfileFields({
    required bool surveyCompleted,
    required String? profession,
    required String interestText,
  }) {
    if (surveyCompleted) {
      if (profession != null) return validateSurveyFull(profession: profession, interestText: interestText);
      if (interestText.length < 4) return 'Ceritakan minat / deskripsi bantuan Anda minimal 4 karakter.';
    } else if (profession != null && profession.isNotEmpty) {
      final profErr = validateSurveyProfession(profession);
      if (profErr != null) return profErr;
    }
    if (interestText.length > 400 || AuthInputSecurity.hasUnsafePayload(interestText)) {
      return 'Minat / Deskripsi maksimal 400 karakter dan tanpa karakter berbahaya.';
    }
    return null;
  }

  static ({String? error, String? normalized}) _validateOptionalPhone(String? rawPhone) {
    final trimmed = rawPhone?.trim() ?? '';
    if (trimmed.isEmpty || trimmed == '+62') return (error: null, normalized: null);
    if (AuthInputSecurity.hasUnsafePayload(rawPhone!)) {
      return (error: 'Nomor telepon mengandung karakter tidak aman.', normalized: null);
    }
    final check = validateIndonesianPhoneInput(rawPhone);
    return check.valid ? (error: null, normalized: check.normalized) : (error: check.errorMessage, normalized: null);
  }

  static Future<String?> saveProfile({
    required AuthSessionService? authSession,
    required String rawDisplayName,
    String? rawProfession,
    String rawInterestText = '',
    bool? surveyOfferOptIn,
    String? rawBio,
    String? rawPhone,
    String? rawLinkedin,
    String? rawInstagram,
    String? rawFacebook,
    String? avatarData,
  }) async {
    final displayName = rawDisplayName.trim();
    final profession = rawProfession?.trim();
    final interestText = rawInterestText.trim();
    if (displayName.isEmpty) return 'Nama tampilan tidak boleh kosong.';
    if (displayName.length > 50 || AuthInputSecurity.hasUnsafePayload(displayName)) {
      return 'Nama tampilan maksimal 50 karakter dan tanpa karakter berbahaya.';
    }
    final surveyErr = _validateSurveyProfileFields(
      surveyCompleted: authSession?.currentSession?.surveyCompleted == true,
      profession: profession,
      interestText: interestText,
    );
    if (surveyErr != null) return surveyErr;
    final phoneRes = _validateOptionalPhone(rawPhone);
    if (phoneRes.error != null) return phoneRes.error;
    String? normalizedLi;
    if (rawLinkedin != null) {
      final liCheck = validateLinkedInInput(rawLinkedin);
      if (!liCheck.valid) return liCheck.errorMessage;
      normalizedLi = liCheck.normalized;
    }
    String? normalizedIg;
    if (rawInstagram != null) {
      final igCheck = validateInstagramInput(rawInstagram);
      if (!igCheck.valid) return igCheck.errorMessage;
      normalizedIg = igCheck.normalized;
    }
    String? normalizedFb;
    if (rawFacebook != null) {
      final fbCheck = validateFacebookInput(rawFacebook);
      if (!fbCheck.valid) return fbCheck.errorMessage;
      normalizedFb = fbCheck.normalized;
    }
    if (authSession == null || authSession.currentSession == null) {
      return '__PREVIEW__';
    }
    await authSession.updateProfile(
      displayName: displayName,
      profession: profession,
      interestText: interestText,
      surveyOfferOptIn: surveyOfferOptIn,
      bio: rawBio?.trim(),
      phone: phoneRes.normalized,
      linkedin: normalizedLi,
      instagram: normalizedIg,
      facebook: normalizedFb,
      avatarData: avatarData,
    );
    return null;
  }

  static Future<String?> changePassword({
    required AuthSessionService? authSession,
    ApiClient? api,
    required String currentPassword,
    required String newPassword,
    required String confirmPassword,
  }) async {
    if (currentPassword.isEmpty || newPassword.length < 8) {
      return 'Password baru minimal 8 karakter.';
    }
    if (newPassword != confirmPassword) {
      return 'Konfirmasi password tidak cocok.';
    }
    final session = authSession?.currentSession;
    if (authSession == null || session == null) {
      return 'Sesi login aktif diperlukan untuk mengganti password.';
    }
    await authSession.changePassword(
      currentPassword: currentPassword,
      newPassword: newPassword,
    );
    return null;
  }

  static Future<String?> deleteAccount({
    required AuthSessionService? authSession,
    String? password,
    bool confirmed = false,
  }) async {
    if ((password == null || password.isEmpty) && !confirmed) {
      return 'Konfirmasi penghapusan akun diperlukan.';
    }
    if (authSession == null || authSession.currentSession == null) {
      return 'Tidak ada sesi aktif.';
    }
    try {
      await authSession.deleteOwnAccount(password: password, confirmed: confirmed);
      return null;
    } on ApiHttpException catch (err) {
      recordHandledError('ProfileDelete', err);
      return extractReadableApiError(err, fallback: 'Penghapusan akun tidak dapat diproses saat ini.');
    } on Exception catch (err) {
      recordHandledError('ProfileDelete', err);
      return extractReadableApiError(err, fallback: 'Penghapusan akun tidak dapat diproses saat ini.');
    }
  }
}
