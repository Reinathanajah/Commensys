import 'package:flutter/material.dart';

import '../../../services/auth_session_service.dart';
import '../../../services/profile_validation.dart';
import '../profile_settings_actions.dart';

class ProfileSettingsControllers {
  final displayName = TextEditingController();
  final phone = TextEditingController();
  final profession = TextEditingController();
  final interest = TextEditingController();
  final linkedin = TextEditingController();
  final instagram = TextEditingController();
  final facebook = TextEditingController();
  bool offerOptIn = true;
  String lastSig = '';

  String? syncFromSession(AuthSession? s, {bool force = false}) {
    final sig = '${s?.userId ?? ''}|${s?.displayName ?? ''}|${s?.phone ?? ''}|'
        '${s?.profession ?? ''}|${s?.interestText ?? ''}|${s?.linkedin ?? ''}|'
        '${s?.instagram ?? ''}|${s?.facebook ?? ''}|${s?.surveyOfferOptIn ?? true}|${s?.avatarData ?? ''}';
    if (!force && sig == lastSig) return null;
    displayName.text = s?.displayName ?? 'Warga Siaga';
    phone.text = prefillIndonesiaPhone(s?.phone);
    profession.text = s?.profession ?? '';
    interest.text = s?.interestText ?? '';
    linkedin.text = s?.linkedin ?? '';
    final igHandle = (s?.instagram ?? '').trim();
    instagram.text = igHandle.isEmpty ? '' : (igHandle.contains('instagram.com') ? igHandle : 'https://www.instagram.com/$igHandle');
    facebook.text = s?.facebook ?? '';
    offerOptIn = s?.surveyOfferOptIn ?? true;
    lastSig = sig;
    return s?.avatarData;
  }

  void dispose() {
    for (final c in [displayName, phone, profession, interest, linkedin, instagram, facebook]) {
      c.dispose();
    }
  }
}

Future<String?> runSaveProfileOp({
  required AuthSessionService? authSession,
  required String rawDisplayName,
  String? rawPhone,
  String? rawProfession,
  required String rawInterestText,
  String? rawLinkedin,
  String? rawInstagram,
  String? rawFacebook,
  bool? surveyOfferOptIn,
  String? avatarData,
  required void Function(String msg, Color bg) onSnack,
  VoidCallback? onSaved,
}) async {
  final err = await ProfileSettingsActions.saveProfile(
    authSession: authSession,
    rawDisplayName: rawDisplayName,
    rawPhone: rawPhone,
    rawProfession: rawProfession,
    rawInterestText: rawInterestText,
    rawLinkedin: rawLinkedin,
    rawInstagram: rawInstagram,
    rawFacebook: rawFacebook,
    surveyOfferOptIn: surveyOfferOptIn,
    avatarData: avatarData,
  );
  if (err == '__PREVIEW__') {
    onSnack('Profil tervalidasi (mode pratinjau tanpa sesi aktif).', const Color(0xFF1D4ED8));
    return null;
  }
  if (err != null) return err;
  onSaved?.call();
  onSnack('Profil berhasil diperbarui.', const Color(0xFF15803D));
  return null;
}
