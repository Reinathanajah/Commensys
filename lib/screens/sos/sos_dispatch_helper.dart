import 'dart:async';

import 'package:flutter/services.dart';

import '../../models/incident.dart';
import '../../services/api/api_http_exception.dart';
import '../../services/app_error_logger.dart';
import '../../widgets/camera/incident_media_upload_helper.dart';
import 'sos_actions.dart';
import 'sos_screen_controller.dart';

Timer startSosCountdownTimer({
  required bool Function() isDisposed,
  required int Function() getSeconds,
  required ValueChanged<int> onTick,
  required VoidCallback onComplete,
}) {
  return Timer.periodic(const Duration(seconds: 1), (timer) {
    if (isDisposed()) return timer.cancel();
    final sec = getSeconds();
    if (sec <= 1) {
      timer.cancel();
      HapticFeedback.vibrate();
      onComplete();
    } else {
      HapticFeedback.mediumImpact();
      onTick(sec - 1);
    }
  });
}

bool _hasBlockingActiveBroadcast(SosScreenController controller) {
  final active = controller.coherence?.activeReporterBroadcast;
  if (active == null) return false;
  if (!controller.isDisposed) {
    controller.trackIncident(active);
    controller.onFeedback?.call(
      'Laporan aktif (${active.id}) masih diproses. Selesaikan atau batalkan sebelum mengirim lagi.',
    );
  }
  return true;
}

void _notifySosError(SosScreenController controller, String area, String prefix, Object error) {
  recordHandledError(area, error);
  if (!controller.isDisposed) controller.onFeedback?.call('$prefix: ${extractReadableApiError(error, fallback: "$error")}');
}

Future<void> dispatchControllerSos(SosScreenController controller) async {
  if (_hasBlockingActiveBroadcast(controller)) return;
  final key = 'sos-${DateTime.now().millisecondsSinceEpoch}';
  final username = controller.authSession?.currentSession?.username ?? 'pelapor';
  try {
    final incident = await dispatchSosOrVoiceIncident(
      api: controller.api, coherence: controller.coherence, authSession: controller.authSession,
      liveLocation: controller.liveLocation, fallbackGpsAccuracy: controller.gpsAccuracy,
      idempotencyKey: key, category: controller.selectedCategory,
      description: 'Sinyal darurat satu ketukan diaktifkan oleh $username.',
    );
    if (!controller.isDisposed) controller.trackIncident(incident);
  } on ApiHttpException catch (error) {
    _notifySosError(controller, 'SosDispatch', 'SOS gagal dikirim', error);
  } on Exception catch (error) {
    _notifySosError(controller, 'SosDispatch', 'SOS gagal dikirim', error);
  }
}

Future<void> submitControllerForm(SosScreenController controller) async {
  final draft = controller.draft;
  if (draft.isSubmitting || _hasBlockingActiveBroadcast(controller)) return;
  final username = controller.authSession?.currentSession?.username ?? 'pelapor';
  final title = draft.titleController.text.trim().isEmpty ? 'Laporan Kejadian (${draft.category})' : draft.titleController.text.trim();
  final narrative = draft.narrativeController.text.trim().isEmpty ? 'Laporan situasi darurat resmi dari $username di lokasi kejadian.' : draft.narrativeController.text.trim();
  draft.setSubmitting(true);
  try {
    final auth = controller.authSession?.currentSession?.authorizationHeader;
    final uploaded = draft.mediaItems.isNotEmpty ? await uploadIncidentMediaItems(api: controller.api, items: draft.mediaItems, authorizationHeader: auth) : const <Map<String, dynamic>>[];
    final firstVideoUrl = uploaded.where((m) => m['kind'] == 'video').firstOrNull?['url'] as String?;
    final Incident incident = await submitSosFormIncident(
      api: controller.api, coherence: controller.coherence, authSession: controller.authSession,
      liveLocation: controller.liveLocation, fallbackGpsAccuracy: controller.gpsAccuracy, title: title, narrative: narrative, category: draft.category,
      photo: draft.media.primaryPhoto ?? draft.capturedPhoto, photoData: draft.photoData, photoMimeType: draft.photoMimeType,
      videoUrl: firstVideoUrl, mediaItems: uploaded, voiceData: draft.voiceData, voiceMimeType: draft.voiceMimeType, voiceDuration: draft.voiceDuration,
    );
    if (controller.isDisposed) return;
    draft.resetAfterSubmit(); controller.mutate(() => controller.reporterMode = 'sos'); controller.trackIncident(incident);
    controller.onFeedback?.call('Laporan Resmi Berhasil Dikirim!', isSuccess: true);
  } on ApiHttpException catch (error) {
    _notifySosError(controller, 'SosFormSubmit', 'Laporan gagal dikirim', error);
  } on Exception catch (error) {
    _notifySosError(controller, 'SosFormSubmit', 'Laporan gagal dikirim', error);
  } finally {
    if (!controller.isDisposed) draft.setSubmitting(false);
  }
}
