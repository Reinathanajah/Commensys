import 'package:flutter/material.dart';
import 'package:record/record.dart';

import '../../../../models/incident.dart';
import '../../../../services/api/api_http_exception.dart';
import '../../../../services/app_error_logger.dart';
import '../../../../services/media/media_preupload_cache.dart';
import '../../../../services/media_capture_service.dart';
import '../../../camera/incident_media_upload_helper.dart';
import '../../../camera/kalceria_video_trimmer_bar.dart';
import '../../../profile/profile_motion.dart';
import '../../../receipt/evidence_photo_modal.dart';
import '../../../receipt/evidence_video_modal.dart';
import '../../../voice/io/web_audio_recorder.dart';
import '../../../voice/voice_report_dialog.dart';
import 'inform_event_buffer_controller.dart';
import 'inform_event_payload_sender.dart';

Future<void> pickInformFormPhoto(BuildContext context, InformEventBufferController controller, dynamic mediaService) async {
  final quotaBlock = controller.media.canStartNextCapture();
  if (quotaBlock != null) { controller.setError(quotaBlock); return; }
  final MediaCaptureService svc = mediaService is MediaCaptureService ? mediaService : MediaCaptureService();
  try {
    final shot = await svc.captureMediaWithCamera(context, allowVideo: true);
    if (shot == null || !context.mounted) return;
    controller.addMedia(shot);
  } on MediaCaptureException catch (e) { recordHandledError('InformMedia', e); controller.setError('$e'); } on Exception catch (e) { recordHandledError('InformMedia', e); controller.setError('$e'); }
}

/// Read-only preview for an already-captured photo (no post-capture editing allowed).
Future<void> previewInformFormPhotoAt(BuildContext context, InformEventBufferController controller, int index) async {
  if (index < 0 || index >= controller.mediaItems.length) return;
  final current = controller.mediaItems[index];
  if (current.isVideo || !context.mounted) return;
  final dataUri = current.base64Data.isNotEmpty
      ? 'data:${current.mimeType};base64,${current.base64Data}'
      : current.path;
  await showEvidencePhotoModal(
    context,
    photoUrl: dataUri,
    title: current.fileName ?? 'Foto Terlampir',
  );
}

/// Read-only playback preview for an already-captured video (no trimming or editing allowed).
Future<void> previewInformFormVideoAt(BuildContext context, InformEventBufferController controller, int index) async {
  if (index < 0 || index >= controller.mediaItems.length) return;
  final current = controller.mediaItems[index];
  if (!current.isVideo || !context.mounted) return;
  await showEvidenceVideoModal(
    context,
    videoUrl: current.path,
    title: current.fileName ?? 'Video Terlampir',
    durationLabel: formatMediaDuration(current.durationSeconds),
    capturedVideo: current,
  );
}

Future<void> openInformFormVoiceRecorder(BuildContext context, InformEventBufferController controller, {AudioRecorder? recorder}) async {
  WebCleanAudioRecorder.primeAudioContext();
  final emergency = controller.isEmergencySos;
  await showProfileGenieDialog<void>(
    context, barrierLabel: 'Rekam Catatan Suara', barrierColor: Colors.transparent,
    builder: (dialogCtx) => VoiceReportDialog(
      recorder: recorder, isEmergency: emergency, title: emergency ? 'Rekam Suara Darurat' : 'Rekam Catatan Suara',
      submitTooltip: 'Lampirkan Catatan Suara',
      onSubmittedWithAudioMime: (duration, data, mime) {
        controller.setVoice(duration: duration, data: data, mimeType: mime);
        if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
      },
      onCanceled: () { if (dialogCtx.mounted) Navigator.of(dialogCtx).pop(); },
    ),
  );
}

String? _validateInformBufferInputs(InformEventBufferController c, String title, String desc) {
  if (c.selectedCategory == null) return 'Pilih kategori kejadian terlebih dahulu.';
  if (title.isEmpty) return 'Judul singkat kejadian wajib diisi.';
  if (!c.isEmergencySos && desc.isEmpty && c.mediaItems.isEmpty && c.voiceData == null) {
    return 'Isi deskripsi atau lampirkan foto/video/suara.';
  }
  return null;
}

Future<Incident> _dispatchValidatedInformReport(
  InformEventBufferController c, {
  required String title,
  required String desc,
}) async {
  final auth = c.authSession?.currentSession?.authorizationHeader;
  final items = c.mediaItems;
  final primaryPhoto = c.media.primaryPhoto;
  final voiceReady = await c.preupload.awaitReadyUrls(
    photo: primaryPhoto,
    voiceData: c.voiceData,
    voiceMimeType: c.voiceMimeType,
  );
  final uploadedMedia = items.isNotEmpty
      ? await _resolveMultiMediaUrls(c, items, auth)
      : const <Map<String, dynamic>>[];
  final firstPhotoUrl = voiceReady.photoUrl ?? (uploadedMedia.where((m) => m['kind'] == 'photo').firstOrNull?['url'] as String?);
  final firstVideoUrl = uploadedMedia.where((m) => m['kind'] == 'video').firstOrNull?['url'] as String?;
  final hasPhotoUrl = firstPhotoUrl != null && firstPhotoUrl.isNotEmpty;
  final created = await submitReportPayload(
    api: c.api,
    coherence: c.coherence,
    authSession: c.authSession,
    liveLocation: c.liveLocation,
    title: title,
    description: desc.isEmpty ? 'Laporan cepat ${c.selectedCategory}.' : desc,
    category: c.selectedCategory!,
    point: c.point!,
    locSource: c.locSource,
    accuracy: c.accuracy,
    locationName: c.locationName,
    locationToken: c.locationToken,
    photo: hasPhotoUrl ? null : primaryPhoto,
    photoUrl: firstPhotoUrl,
    videoUrl: firstVideoUrl,
    mediaItems: uploadedMedia,
    voiceData: c.voiceData,
    voiceMimeType: c.voiceMimeType,
    voiceUrl: voiceReady.voiceUrl,
    voiceDuration: c.voiceDuration,
    isQuickSos: c.isEmergencySos,
    channel: c.isEmergencySos ? 'sos' : 'form',
  );
  if (c.isEmergencySos && c.homeController != null && !c.homeController!.isDisposed) {
    c.homeController!.trackIncident(created);
  }
  return created;
}

Future<Incident?> submitInformEventBuffer(
  InformEventBufferController c, {
  BuildContext? context,
}) async {
  if (c.isSubmitting || c.isBusyLocation) return null;
  final title = c.titleController.text.trim();
  final desc = c.descController.text.trim();
  final inputErr = _validateInformBufferInputs(c, title, desc);
  if (inputErr != null) {
    c.setError(inputErr);
    return null;
  }
  if (context != null && !await c.prepareLocationForSubmit(context)) return null;
  if (!c.confirmed || c.point == null) {
    c.setError('Pilih pin lokasi kejadian.');
    return null;
  }
  c.setError(null);
  c.setSubmitting(true);
  try {
    return await _dispatchValidatedInformReport(c, title: title, desc: desc);
  } on ApiHttpException catch (err) {
    recordHandledError('InformSubmit', err);
    c.setError(formatInformEventErrorMessage(err));
    return null;
  } on Exception catch (err) {
    recordHandledError('InformSubmit', err);
    c.setError(formatInformEventErrorMessage(err));
    return null;
  } finally {
    c.setSubmitting(false);
  }
}

Future<List<Map<String, dynamic>>> _resolveMultiMediaUrls(InformEventBufferController c, List<CapturedPhoto> items, String? auth) async {
  final pending = <CapturedPhoto>[], ready = <Map<String, dynamic>>[];
  for (final item in items) {
    final warmed = c.preupload.peekResolvedUrl(item) ?? await c.preupload.awaitKey(MediaPreuploadCache.photoKey(item), budget: const Duration(milliseconds: 800));
    if (warmed != null && warmed.isNotEmpty) {
      ready.add({
        'kind': item.isVideo ? 'video' : 'photo', 'url': warmed, 'mime_type': item.mimeType,
        if (item.fileName != null) 'file_name': item.fileName, 'size_bytes': item.sizeBytes,
        if (item.durationSeconds != null) 'duration_s': item.durationSeconds,
        if (item.trimStartSeconds != null) 'trim_start_s': item.trimStartSeconds,
        if (item.trimEndSeconds != null) 'trim_end_s': item.trimEndSeconds,
        if (item.rotationDegrees % 360 != 0) 'rotation_deg': item.rotationDegrees % 360,
      });
    } else { pending.add(item); }
  }
  if (pending.isNotEmpty) ready.addAll(await uploadIncidentMediaItems(api: c.api, items: pending, authorizationHeader: auth));
  return ready;
}

String formatInformEventErrorMessage(Object err) {
  var raw = (err is ApiHttpException) ? extractReadableApiError(err, fallback: err.toString().trim()) : err.toString().trim();
  raw = raw.replaceFirst(RegExp(r'^(Bad state|Exception|StateError):\s*'), '');
  final dup = RegExp(r'(?:Anda sudah memiliki (?:laporan|siaran) aktif|Active incident already exists)\s*\(([A-Za-z0-9_-]+)\)').firstMatch(raw);
  if (dup != null) return 'Anda sudah memiliki laporan aktif (${dup.group(1)}). Selesaikan terlebih dahulu sebelum membuat laporan baru.';
  return 'Pengiriman event gagal: $raw';
}
