import 'dart:async';
import 'package:flutter/material.dart';
import 'package:record/record.dart';

import '../../services/app_error_logger.dart';
import '../permissions/hardware_permission_dialog.dart';
import 'voice_controls.dart';
import 'voice_dialog_shell.dart';
import 'voice_recorder_session.dart';
import 'voice_recording_ticker.dart';
import 'voice_submit_helper.dart';
import 'voice_waveform_bar.dart';

class VoiceReportDialog extends StatefulWidget {
  final void Function(String duration)? onSubmitted;
  final FutureOr<void> Function(String duration, String? audioData)? onSubmittedWithAudio;
  final FutureOr<void> Function(String duration, String? audioData, String? mimeType)? onSubmittedWithAudioMime;
  final VoidCallback onCanceled;
  final AudioRecorder? recorder;
  final String? title;
  final bool isEmergency;
  final String submitTooltip;

  const VoiceReportDialog({
    super.key, this.onSubmitted, this.onSubmittedWithAudio, this.onSubmittedWithAudioMime,
    required this.onCanceled, this.recorder, this.title,
    this.isEmergency = true, this.submitTooltip = 'Kirim Catatan Suara',
  }) : assert(onSubmitted != null || onSubmittedWithAudio != null || onSubmittedWithAudioMime != null);

  @override
  State<VoiceReportDialog> createState() => _VoiceReportDialogState();
}

class _VoiceReportDialogState extends State<VoiceReportDialog> {
  final ValueNotifier<double> _ampNotifier = ValueNotifier<double>(0.05);
  final ValueNotifier<int> _ampTickNotifier = ValueNotifier<int>(0);
  final ValueNotifier<List<double>?> _pcmTraceNotifier = ValueNotifier<List<double>?>(null);
  final ValueNotifier<int> _dotNotifier = ValueNotifier<int>(1);
  final ValueNotifier<int> _elapsedNotifier = ValueNotifier<int>(0);
  bool _isPaused = false, _isSubmitting = false;
  String? _statusMessage;
  late final VoiceRecorderSession _session = VoiceRecorderSession(injected: widget.recorder);
  late final VoiceRecordingTicker _ticker = VoiceRecordingTicker(
    session: _session, isActive: () => !_isPaused && mounted,
    onSecondTick: () => _elapsedNotifier.value += 1,
    onAmplitudeTick: (amp) {
      if (!mounted) return;
      _ampNotifier.value = amp;
      _pcmTraceNotifier.value = _session.latestPcmTrace;
      _ampTickNotifier.value += 1;
      final nextDots = ((_ticker.phaseTick ~/ 9) % 3) + 1;
      if (_dotNotifier.value != nextDots) _dotNotifier.value = nextDots;
    },
  );

  @override
  void initState() { super.initState(); _beginRecording(); }

  Future<void> _beginRecording() async {
    final err = await _session.start();
    if (!mounted) return;
    setState(() => _statusMessage = err);
    if (err == null && _session.recordingStarted) { _ticker.start(); } else { _ticker.cancel(); }
  }

  Future<void> _openPermissionHelpDialog() async {
    final retry = await HardwarePermissionDialog.show(context, kind: HardwareKind.microphone, detailMessage: _statusMessage ?? 'Commensys memerlukan akses mikrofon.');
    if (retry && mounted) await _beginRecording();
  }

  Future<void> _togglePause() async {
    final nextState = !_isPaused;
    try {
      await _session.togglePause(nextState);
      if (mounted) setState(() => _isPaused = nextState);
    } on StateError catch (e, st) {
      recordHandledError('voice.toggle_pause', e, st);
    } on Exception catch (e, st) {
      recordHandledError('voice.toggle_pause', e, st);
    }
  }

  Future<void> _cancel() async { _ticker.cancel(); await _session.cancelAndStop(); widget.onCanceled(); }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    if (!_session.recordingStarted) {
      setState(() => _statusMessage = _session.permissionDenied
          ? 'Aktifkan izin mikrofon lalu tekan Coba Lagi sebelum mengirim.'
          : (_statusMessage ?? 'Perekam suara belum aktif. Ulangi sebelum mengirim.'));
      return;
    }
    setState(() => _isSubmitting = true);
    _ticker.cancel();
    try {
      await dispatchVoiceSubmission(
        session: _session, elapsedSeconds: _elapsedNotifier.value,
        onStatus: (msg) { if (mounted) setState(() => _statusMessage = msg); },
        onSubmitted: widget.onSubmitted, onSubmittedWithAudio: widget.onSubmittedWithAudio, onSubmittedWithAudioMime: widget.onSubmittedWithAudioMime,
      );
    } finally { if (mounted) setState(() => _isSubmitting = false); }
  }

  @override
  void dispose() {
    _ticker.cancel();
    _session.dispose();
    _ampNotifier.dispose();
    _ampTickNotifier.dispose();
    _pcmTraceNotifier.dispose();
    _dotNotifier.dispose();
    _elapsedNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final live = !_isPaused && _session.recordingStarted;
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    const recStyle = TextStyle(fontFamily: 'Arial', fontFamilyFallback: ['sans-serif'], color: Color(0xFFC81E1E), fontSize: 15, fontWeight: FontWeight.w400);

    return VoiceDialogShell(children: [
      Row(mainAxisSize: MainAxisSize.min, children: [
        const Text('Recording', style: recStyle),
        SizedBox(
          width: 18,
          child: ValueListenableBuilder<int>(
            valueListenable: _dotNotifier,
            builder: (_, step, __) => Text(reducedMotion || !live ? '...' : '.' * step, style: recStyle),
          ),
        ),
      ]),
      const SizedBox(height: 12),
      VoiceWaveformBar(
        isActive: live,
        normalizedAmplitude: _ampNotifier.value,
        levelListenable: _ampNotifier,
        sampleTickListenable: _ampTickNotifier,
        pcmTraceListenable: _pcmTraceNotifier,
      ),
      if (_statusMessage != null)
        VoicePermissionNotice(statusMessage: _statusMessage!, permissionDenied: _session.permissionDenied, onRetry: _beginRecording, onOpenGuide: _openPermissionHelpDialog),
      const SizedBox(height: 12),
      ValueListenableBuilder<int>(
        valueListenable: _elapsedNotifier,
        builder: (_, secs, __) => Text(formatVoiceDuration(secs), style: const TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 24, fontWeight: FontWeight.w400, letterSpacing: 1.6, fontFeatures: [FontFeature.tabularFigures()])),
      ),
      const SizedBox(height: 18),
      VoiceActionControls(isPaused: _isPaused, isSubmitting: _isSubmitting, submitTooltip: widget.submitTooltip, onCancel: _cancel, onTogglePause: _togglePause, onSubmit: _submit),
    ]);
  }
}
