import 'dart:async';
import 'dart:convert';
import 'package:cross_file/cross_file.dart';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

import '../../services/app_error_logger.dart';
import '../../services/audio/voice_waveform_extractor.dart';
import '../../services/media_capture_service.dart';
import 'io/temp_audio_file.dart';
import 'io/web_audio_recorder.dart';
import 'voice_amplitude_normalizer.dart';

class VoiceRecorderSession {
  final AudioRecorder recorder;
  final bool ownsRecorder, _useNativeWeb;
  final WebCleanAudioRecorder? _webRec;
  final VoiceAmplitudeNormalizer _nativeNormalizer = VoiceAmplitudeNormalizer();
  final List<double> _recordedSamples = <double>[];
  String activeMimeType = kIsWeb ? 'audio/webm' : 'audio/mp4';
  bool recordingStarted = false, permissionDenied = false;
  String? _activeTempPath;

  VoiceRecorderSession({AudioRecorder? injected})
      : ownsRecorder = injected == null,
        _useNativeWeb = kIsWeb && injected == null,
        _webRec = (kIsWeb && injected == null) ? WebCleanAudioRecorder() : null,
        recorder = injected ?? AudioRecorder();

  List<double>? get latestPcmTrace =>
      (_useNativeWeb && _webRec != null) ? _webRec.latestPcmTrace : null;

  Future<String?> start() async {
    _recordedSamples.clear();
    _nativeNormalizer.reset();
    if (_useNativeWeb && _webRec != null && _webRec.isAvailable) {
      final err = await _webRec.start();
      activeMimeType = _webRec.activeMimeType;
      permissionDenied = err != null && err.toLowerCase().contains('izin');
      recordingStarted = err == null;
      return err;
    }
    try {
      final hasPerm = await recorder.hasPermission();
      if (!hasPerm) {
        permissionDenied = true;
        recordingStarted = false;
        return 'Izin mikrofon diperlukan untuk merekam catatan suara nyata.';
      }
      if (kIsWeb) {
        activeMimeType = 'audio/webm';
        _activeTempPath = null;
        await recorder.start(const RecordConfig(encoder: AudioEncoder.opus, bitRate: 128000, sampleRate: 48000, numChannels: 1, echoCancel: false, noiseSuppress: true, autoGain: false), path: '');
      } else {
        activeMimeType = 'audio/mp4';
        final path = buildTempAudioPath('commencys_${DateTime.now().millisecondsSinceEpoch}.m4a');
        _activeTempPath = path;
        await recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 128000, sampleRate: 48000, numChannels: 1, echoCancel: false, noiseSuppress: true, autoGain: false), path: path);
      }
      permissionDenied = false;
      recordingStarted = true;
      return null;
    } on StateError catch (e, st) { return _onStartError(e, st); } on Exception catch (e, st) { return _onStartError(e, st); }
  }

  String _onStartError(Object e, StackTrace st) {
    recordHandledError('voice.recorder_start', e, st);
    final classified = MediaCaptureService.classifyPlatformError(e);
    recordingStarted = false;
    permissionDenied = classified.kind == MediaCaptureFailureKind.permissionDenied;
    return permissionDenied ? classified.message : 'Perekam suara gagal dimulai: ${classified.message}';
  }

  Future<double?> sampleAmplitudeNormalized() async {
    final double? val;
    if (_useNativeWeb && _webRec != null) {
      val = await _webRec.sampleAmplitudeNormalized();
    } else {
      final amp = await recorder.getAmplitude().timeout(const Duration(milliseconds: 250));
      final db = amp.current.isFinite ? amp.current : -78.0;
      val = _nativeNormalizer.normalizeDb(db);
    }
    if (val != null && val.isFinite) _recordedSamples.add(val.clamp(0.05, 1.0));
    return val;
  }

  Future<void> togglePause(bool pause) async {
    if (!recordingStarted) return;
    if (_useNativeWeb && _webRec != null) return pause ? _webRec.pause() : _webRec.resume();
    if (pause) { if (await recorder.isRecording()) await recorder.pause(); }
    else if (await recorder.isPaused()) { await recorder.resume(); }
  }

  String _registerEncoded(Uint8List bytes) {
    final b64 = base64Encode(bytes);
    VoiceWaveformRegistry.instance.registerRecordedAudio(base64Data: b64, micSamples: List<double>.from(_recordedSamples));
    return b64;
  }

  Future<String?> stopAndEncode() async {
    if (!recordingStarted) return null;
    if (_useNativeWeb && _webRec != null) {
      try {
        final res = await _webRec.stop();
        if (res == null || res.bytes.isEmpty) return null;
        activeMimeType = res.mimeType;
        return _registerEncoded(res.bytes);
      } finally { recordingStarted = false; }
    }
    String? stoppedPath;
    try {
      final active = await recorder.isRecording().timeout(const Duration(milliseconds: 250), onTimeout: () => false);
      final paused = await recorder.isPaused().timeout(const Duration(milliseconds: 250), onTimeout: () => false);
      if (!active && !paused) return null;
      stoppedPath = await recorder.stop().timeout(const Duration(milliseconds: 2000), onTimeout: () => null);
      if (stoppedPath == null || stoppedPath.isEmpty) return null;
      final bytes = await XFile(stoppedPath).readAsBytes();
      return bytes.isNotEmpty ? _registerEncoded(bytes) : null;
    } finally {
      recordingStarted = false;
      await deleteTempAudioFile(stoppedPath ?? _activeTempPath);
      _activeTempPath = null;
    }
  }

  Future<void> cancelAndStop() async {
    if (_useNativeWeb && _webRec != null) { recordingStarted = false; await _webRec.cancel(); return; }
    if (!recordingStarted) { await deleteTempAudioFile(_activeTempPath); _activeTempPath = null; return; }
    String? stoppedPath;
    try {
      final active = await recorder.isRecording().timeout(const Duration(milliseconds: 250), onTimeout: () => false);
      final paused = await recorder.isPaused().timeout(const Duration(milliseconds: 250), onTimeout: () => false);
      if (active || paused) stoppedPath = await recorder.stop().timeout(const Duration(milliseconds: 2000), onTimeout: () => null);
    } on StateError catch (e) { ignoreExpectedCleanup('voice.cancel_stop', e); } on Exception catch (e) { ignoreExpectedCleanup('voice.cancel_stop', e); }
    finally {
      recordingStarted = false;
      await deleteTempAudioFile(stoppedPath ?? _activeTempPath);
      _activeTempPath = null;
    }
  }

  void dispose() {
    unawaited(_webRec?.dispose());
    unawaited(deleteTempAudioFile(_activeTempPath));
    _activeTempPath = null;
    if (ownsRecorder) recorder.dispose();
  }
}

String formatVoiceDuration(int totalSeconds) {
  final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
  final s = (totalSeconds % 60).toString().padLeft(2, '0');
  return '$m:$s';
}
