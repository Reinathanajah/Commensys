import 'dart:async';

import '../../services/app_error_logger.dart';
import 'voice_recorder_session.dart';

Future<void> dispatchVoiceSubmission({
  required VoiceRecorderSession session,
  required int elapsedSeconds,
  required void Function(String? message) onStatus,
  void Function(String duration)? onSubmitted,
  FutureOr<void> Function(String duration, String? audioData)? onSubmittedWithAudio,
  FutureOr<void> Function(String duration, String? audioData, String? mimeType)?
      onSubmittedWithAudioMime,
}) async {
  String? audioData;
  try {
    audioData = await session.stopAndEncode();
  } on StateError catch (e) {
    recordHandledError('VoiceSubmit', e);
    onStatus('Gagal menyelesaikan berkas audio: $e');
    return;
  } on Exception catch (e) {
    recordHandledError('VoiceSubmit', e);
    onStatus('Gagal menyelesaikan berkas audio: $e');
    return;
  }
  if (audioData == null || audioData.isEmpty) {
    onStatus('Rekaman suara kosong atau gagal dibaca. Ulangi rekaman sebelum mengirim.');
    return;
  }
  final durationStr = formatVoiceDuration(elapsedSeconds > 0 ? elapsedSeconds : 1);
  if (onSubmittedWithAudioMime != null) {
    await onSubmittedWithAudioMime(durationStr, audioData, session.activeMimeType);
  } else if (onSubmittedWithAudio != null) {
    await onSubmittedWithAudio(durationStr, audioData);
  } else {
    onSubmitted?.call(durationStr);
  }
}
