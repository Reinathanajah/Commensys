import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../../services/api/api_http_exception.dart';
import '../../services/api_client.dart';
import '../../services/app_error_logger.dart';
import '../../services/auth_session_service.dart';
import '../../services/live_location_controller.dart';
import '../../services/reporter_coherence_controller.dart';
import '../../widgets/voice/io/web_audio_recorder.dart';
import '../../widgets/voice/voice_report_dialog.dart';
import 'sos_actions.dart';

void openSosVoiceReportModal({
  required BuildContext context,
  required bool Function() isFormMode,
  required void Function(String duration, String? data, String? mimeType)
  onAttachFormVoice,
  required ApiClient api,
  required ReporterCoherenceController? coherence,
  required AuthSessionService? authSession,
  required LiveLocationController? liveLocation,
  required int fallbackGpsAccuracy,
  required String? selectedCategory,
  required ValueChanged<Incident> onIncidentDispatched,
}) {
  WebCleanAudioRecorder.primeAudioContext();
  showDialog(
    context: context,
    barrierColor: Colors.transparent,
    builder: (ctx) => VoiceReportDialog(
      onSubmittedWithAudioMime: (durationStr, audioData, mimeType) async {
        if (isFormMode()) {
          onAttachFormVoice(durationStr, audioData, mimeType);
          if (ctx.mounted) Navigator.of(ctx).pop();
          return;
        }
        final key = 'voice-sos-${DateTime.now().millisecondsSinceEpoch}';
        try {
          final incident = await dispatchSosOrVoiceIncident(
            api: api,
            coherence: coherence,
            authSession: authSession,
            liveLocation: liveLocation,
            fallbackGpsAccuracy: fallbackGpsAccuracy,
            idempotencyKey: key,
            category: selectedCategory,
            description: 'Perekaman laporan suara darurat ($durationStr).',
            voiceData: audioData,
            voiceMimeType: mimeType,
            voiceDuration: durationStr,
          );
          if (context.mounted) onIncidentDispatched(incident);
        } on ApiHttpException catch (error) {
          recordHandledError('SosVoiceReport', error);
          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Catatan suara gagal dikirim: ${extractReadableApiError(error)}')));
        } on Exception catch (error) {
          recordHandledError('SosVoiceReport', error);
          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Catatan suara gagal dikirim: ${extractReadableApiError(error)}')));
        } finally {
          if (ctx.mounted) Navigator.of(ctx).pop();
        }
      },
      onCanceled: () => Navigator.of(ctx).pop(),
    ),
  );
}
