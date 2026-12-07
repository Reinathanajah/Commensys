import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../../../services/app_error_logger.dart';
import 'web_audio_meter_helper.dart';

class WebCleanAudioResult {
  final Uint8List bytes;
  final String mimeType;
  const WebCleanAudioResult(this.bytes, this.mimeType);
}

class WebCleanAudioRecorder {
  web.MediaStream? _stream;
  web.MediaStream? _meterStream;
  web.MediaRecorder? _recorder;
  final WebAudioMeter _meter = WebAudioMeter();
  final List<web.Blob> _chunks = [];
  Completer<WebCleanAudioResult?>? _stopCompleter;
  String _mime = 'audio/webm';
  List<double>? _latestPcmTrace;

  bool get isAvailable => true;
  String get activeMimeType => _mime;
  List<double>? get latestPcmTrace => _latestPcmTrace;

  static void primeAudioContext() => WebAudioMeter.primeSharedContext();

  bool _hasMediaDevicesApi() {
    try {
      final nav = web.window.navigator as JSObject;
      final md = nav.getProperty('mediaDevices'.toJS);
      if (md == null || md.isUndefinedOrNull) return false;
      final gum = (md as JSObject).getProperty('getUserMedia'.toJS);
      return gum != null && !gum.isUndefinedOrNull;
    } on Object {
      return false;
    }
  }

  bool _isPermissionError(Object err) {
    final msg = '$err'.toLowerCase();
    return msg.contains('notallowed') || msg.contains('denied') || msg.contains('permission');
  }

  Future<bool> hasPermission() async {
    if (!_hasMediaDevicesApi()) return false;
    try {
      final ms = await web.window.navigator.mediaDevices.getUserMedia(web.MediaStreamConstraints(audio: true.toJS)).toDart;
      _stopStreamTracks(ms);
      return true;
    } on Object catch (err) {
      ignoreExpectedCleanup('voice.web_perm', err);
      return false;
    }
  }

  Future<web.MediaStream> _acquireMicStream() async {
    if (!_hasMediaDevicesApi()) {
      throw StateError('Mikrofon membutuhkan koneksi aman (HTTPS atau localhost).');
    }
    final md = web.window.navigator.mediaDevices;
    try {
      // Disable autoGainControl so soft whispers and loud speech retain true acoustic contrast.
      return await md.getUserMedia(web.MediaStreamConstraints(audio: {
        'echoCancellation': false,
        'noiseSuppression': true,
        'autoGainControl': false,
        'channelCount': 1,
      }.jsify()!)).toDart;
    } on Object catch (err) {
      if (_isPermissionError(err)) rethrow;
      ignoreExpectedCleanup('voice.web_mic_fallback', err);
      return md.getUserMedia(web.MediaStreamConstraints(audio: true.toJS)).toDart;
    }
  }

  web.MediaRecorder _createRecorder(web.MediaStream stream, String picked) {
    if (picked.isNotEmpty) {
      try {
        return web.MediaRecorder(stream, web.MediaRecorderOptions(mimeType: picked, audioBitsPerSecond: 128000));
      } on Object catch (err) {
        ignoreExpectedCleanup('voice.web_mr_bps_fallback', err);
      }
      try {
        return web.MediaRecorder(stream, web.MediaRecorderOptions(mimeType: picked));
      } on Object catch (err) {
        ignoreExpectedCleanup('voice.web_mr_mime_fallback', err);
      }
    }
    return web.MediaRecorder(stream);
  }

  Future<String> _formatStartError(Object e, StackTrace st) async {
    recordHandledError('voice.web_start', e, st);
    await _cleanup();
    final msg = '$e'.toLowerCase();
    if (_isPermissionError(e)) {
      return 'Izin mikrofon diperlukan untuk merekam catatan suara nyata.';
    }
    if (msg.contains('notfound') || msg.contains('devicesnotfound')) {
      return 'Perangkat mikrofon tidak terdeteksi pada browser atau sistem.';
    }
    if (msg.contains('notreadable') || msg.contains('trackstart')) {
      return 'Mikrofon sedang digunakan oleh aplikasi lain. Tutup aplikasi tersebut lalu coba lagi.';
    }
    if (e is StateError) return e.message;
    return 'Perekam suara gagal dimulai: $e';
  }

  Future<String?> start() async {
    _meter.primeFromUserGesture();
    await cancel();
    try {
      final stream = await _acquireMicStream();
      final picked = _pickSupportedMime();
      _mime = picked.startsWith('audio/mp4') ? 'audio/mp4' : 'audio/webm';
      final rec = _createRecorder(stream, picked);
      _chunks.clear();
      _latestPcmTrace = null;
      rec.ondataavailable = ((web.BlobEvent e) {
        if (e.data.size > 0) _chunks.add(e.data);
      }).toJS;
      rec.onstop = ((web.Event _) {
        _finishStop();
      }).toJS;
      rec.onerror = ((web.Event e) {
        ignoreExpectedCleanup('voice.web_mr_error', e);
      }).toJS;

      // Clone the stream for the live Web Audio analyser so MediaRecorder never contends on the track.
      web.MediaStream meterTarget = stream;
      try {
        final cloned = stream.clone();
        if (cloned.getAudioTracks().toDart.isNotEmpty) {
          _meterStream = cloned;
          meterTarget = cloned;
        }
      } on Object catch (err) {
        ignoreExpectedCleanup('voice.web_stream_clone', err);
      }

      // Meter failure must never prevent MediaRecorder from recording real audio.
      try {
        await _meter.attach(meterTarget);
      } on Object catch (err, st) {
        recordHandledError('voice.web_meter_attach', err, st);
      }

      _stream = stream;
      _recorder = rec;
      rec.start();
      return null;
    } on Object catch (e, st) {
      return _formatStartError(e, st);
    }
  }

  String _pickSupportedMime() {
    for (final c in const ['audio/webm;codecs=opus', 'audio/webm', 'audio/mp4']) {
      try {
        if (web.MediaRecorder.isTypeSupported(c)) return c;
      } on Object catch (_) {}
    }
    return '';
  }

  Future<bool> isRecording() async => _recorder?.state == 'recording';
  Future<bool> isPaused() async => _recorder?.state == 'paused';
  Future<void> pause() async {
    if (_recorder?.state == 'recording') _recorder?.pause();
  }
  Future<void> resume() async {
    if (_recorder?.state == 'paused') _recorder?.resume();
  }

  Future<double?> sampleAmplitudeNormalized() async {
    final sample = _meter.sampleLiveFrame();
    _latestPcmTrace = sample.pcmTrace;
    return sample.level;
  }

  Future<void> _finishStop() async {
    WebCleanAudioResult? result;
    try {
      if (_chunks.isNotEmpty) {
        final blobType = _recorder?.mimeType.isNotEmpty == true ? _recorder!.mimeType : _mime;
        final blob = web.Blob(_chunks.toJS, web.BlobPropertyBag(type: blobType));
        final ab = await blob.arrayBuffer().toDart;
        final bytes = ab.toDart.asUint8List();
        if (bytes.isNotEmpty) {
          result = WebCleanAudioResult(bytes, blobType.contains('mp4') ? 'audio/mp4' : 'audio/webm');
        }
      }
    } on Object catch (err, st) {
      recordHandledError('voice.web_finish_stop', err, st);
    }
    final comp = _stopCompleter;
    _stopCompleter = null;
    await _cleanup();
    if (comp != null && !comp.isCompleted) comp.complete(result);
  }

  Future<WebCleanAudioResult?> stop() async {
    final rec = _recorder;
    if (rec == null || (rec.state != 'recording' && rec.state != 'paused')) {
      await _cleanup();
      return null;
    }
    _stopCompleter = Completer<WebCleanAudioResult?>();
    rec.stop();
    return _stopCompleter!.future.timeout(const Duration(seconds: 3), onTimeout: () async {
      await _cleanup();
      return null;
    });
  }

  Future<void> cancel() async {
    final rec = _recorder;
    if (rec != null && (rec.state == 'recording' || rec.state == 'paused')) {
      rec.onstop = null;
      try {
        rec.stop();
      } on Object catch (err) {
        ignoreExpectedCleanup('voice.web_cancel', err);
      }
    }
    await _cleanup();
  }

  void _stopStreamTracks(web.MediaStream? s) {
    if (s == null) return;
    try {
      for (final t in s.getAudioTracks().toDart) {
        t.enabled = false;
        t.stop();
      }
    } on Object catch (err) {
      ignoreExpectedCleanup('voice.web_track_stop', err);
    }
  }

  Future<void> _cleanup() async {
    _chunks.clear();
    _recorder = null;
    _latestPcmTrace = null;
    await _meter.dispose();
    _stopStreamTracks(_meterStream);
    _meterStream = null;
    _stopStreamTracks(_stream);
    _stream = null;
  }

  Future<void> dispose() => cancel();
}
