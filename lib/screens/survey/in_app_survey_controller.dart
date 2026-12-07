import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../services/api/api_http_exception.dart';
import '../../services/api_client.dart';
import '../../services/app_error_logger.dart';
import '../../services/auth_session_service.dart';
import 'survey_validation_helper.dart';

export 'survey_validation_helper.dart' show kDefaultSurveyProfessions;

class InAppSurveyController extends ChangeNotifier {
  final AuthSessionService? authSession;
  final List<String> suggestedProfessions;

  int step = 0;
  String profession = '';
  String interestText = '';
  bool offerOptIn = true;
  bool isSubmitting = false;
  bool _disposed = false;
  String? errorMessage;
  List<String> detectedLabels = const [];
  List<String> newlyOfferedIds = const [];
  Timer? _debounce;

  InAppSurveyController({required this.authSession, this.suggestedProfessions = kDefaultSurveyProfessions}) {
    final s = authSession?.currentSession;
    if (s != null) {
      offerOptIn = s.surveyOfferOptIn;
      if (s.surveyCompleted) {
        profession = s.profession;
        interestText = s.interestText;
        final labels = s.surveyProfile['detected_labels'];
        detectedLabels = labels is List ? labels.map((e) => e.toString()).toList() : detectLocalSurveyLabels(profession, interestText);
      }
    }
  }

  void selectProfession(String value) {
    profession = value;
    errorMessage = null;
    detectedLabels = detectLocalSurveyLabels(profession, interestText);
    _schedulePreview();
    _notify();
  }

  void setInterestText(String value) {
    interestText = value;
    errorMessage = null;
    detectedLabels = detectLocalSurveyLabels(profession, interestText);
    _schedulePreview();
    _notify();
  }

  void setOfferOptIn(bool value) {
    offerOptIn = true;
    _notify();
  }

  bool nextStep() {
    final err = validateSurveyProfession(profession);
    if (err != null) {
      errorMessage = err;
      _notify();
      return false;
    }
    step = 1;
    errorMessage = null;
    detectedLabels = detectLocalSurveyLabels(profession, interestText);
    _notify();
    unawaited(refreshPreview());
    return true;
  }

  void previousStep() {
    if (step > 0) {
      step = 0;
      errorMessage = null;
      _notify();
    }
  }

  void _schedulePreview() {
    _debounce?.cancel();
    if (profession.trim().isEmpty && interestText.trim().length < 3) return;
    _debounce = Timer(const Duration(milliseconds: 280), refreshPreview);
  }

  Future<void> refreshPreview() async {
    final session = authSession?.currentSession;
    if (session == null || _disposed) return;
    try {
      final res = await authSession!.api.previewSurveyMatching(
        authorizationHeader: session.authorizationHeader, profession: profession, interestText: interestText,
      );
      final raw = res['detected_labels'];
      if (raw is List && raw.isNotEmpty && !_disposed) {
        final next = raw.map((e) => e.toString()).toList();
        if (!listEquals(detectedLabels, next)) { detectedLabels = next; _notify(); }
      }
    } on ApiHttpException catch (err) {
      recordHandledError('SurveyPreview', err);
    } on Exception catch (err) {
      recordHandledError('SurveyPreview', err);
    }
  }

  Future<bool> submit() async {
    final err = validateSurveyFull(profession: profession, interestText: interestText);
    if (err != null) {
      if (profession.trim().length < 2) step = 0;
      errorMessage = err; _notify(); return false;
    }
    if (authSession == null || authSession!.currentSession == null) return true;
    isSubmitting = true; errorMessage = null; _notify();
    try {
      final res = await authSession!.submitSurvey(profession: profession.trim(), interestText: interestText.trim(), offerOptIn: offerOptIn);
      final offered = res['newly_offered_ticket_ids'];
      newlyOfferedIds = offered is List ? offered.map((e) => e.toString()).toList() : const [];
      isSubmitting = false; _notify(); return true;
    } on ApiHttpException catch (err) {
      return _failSurvey(err);
    } on Exception catch (err) {
      return _failSurvey(err);
    }
  }

  bool _failSurvey(Object err) {
    recordHandledError('SurveySubmit', err);
    isSubmitting = false;
    errorMessage = extractReadableApiError(err, fallback: 'Gagal menyimpan survey. Silakan coba lagi.');
    _notify();
    return false;
  }

  void _notify() { if (!_disposed) notifyListeners(); }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    super.dispose();
  }
}
