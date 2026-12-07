import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../../app_error_logger.dart';
import '../media_capture_types.dart';
import '../media_mime_detector.dart';

const List<String> _kVideoMimeCandidates = [
  'video/webm;codecs=vp9,opus',
  'video/webm;codecs=vp8,opus',
  'video/webm;codecs=h264,opus',
  'video/webm',
  'video/mp4;codecs=avc1.42E01E,mp4a.40.2',
  'video/mp4',
];

String pickSupportedVideoRecordingMime() {
  for (final mime in _kVideoMimeCandidates) {
    try {
      if (web.MediaRecorder.isTypeSupported(mime)) return mime;
    } on web.DOMException catch (err) { ignoreExpectedCleanup('media.web_vid_mime', err); }
    on Exception catch (err) { ignoreExpectedCleanup('media.web_vid_mime', err); }
  }
  return '';
}

class WebVideoRecorderSession {
  web.MediaRecorder? _recorder;
  final List<web.Blob> _chunks = <web.Blob>[];
  DateTime? _startedAt;
  String _selectedMime = '';
  Completer<({CapturedPhoto photo, String previewUrl})?>? _stopCompleter;

  bool get isRecording => _recorder != null && _recorder!.state == 'recording';

  void start(web.MediaStream stream) {
    _chunks.clear();
    _selectedMime = pickSupportedVideoRecordingMime();
    _startedAt = DateTime.now();
    final hasAudio = stream.getAudioTracks().toDart.isNotEmpty;
    final options = web.MediaRecorderOptions(
      mimeType: _selectedMime,
      videoBitsPerSecond: 1100000,
      audioBitsPerSecond: hasAudio ? 96000 : 0,
    );
    final recorder = _selectedMime.isNotEmpty ? web.MediaRecorder(stream, options) : web.MediaRecorder(stream);
    _recorder = recorder;

    recorder.ondataavailable = (web.Event evt) {
      final blobEvt = evt as web.BlobEvent;
      if (blobEvt.data.size > 0) _chunks.add(blobEvt.data);
    }.toJS;

    recorder.onstop = (web.Event _) {
      unawaited(_finalizeStop(recorder));
    }.toJS;

    recorder.start(200);
  }

  Future<({CapturedPhoto photo, String previewUrl})?> stop() {
    final rec = _recorder;
    if (rec == null || rec.state == 'inactive') return Future.value(null);
    _stopCompleter ??= Completer<({CapturedPhoto photo, String previewUrl})?>();
    try {
      rec.stop();
    } on web.DOMException catch (err, st) { _failStop(err, st); }
    on Exception catch (err, st) { _failStop(err, st); }
    on Error catch (err, st) { _failStop(err, st); }
    return _stopCompleter!.future;
  }

  void _failStop(Object err, StackTrace st) {
    recordHandledError('media.web_vid_stop', err, st);
    if (_stopCompleter?.isCompleted == false) _stopCompleter!.complete(null);
  }

  void _completeStopSafe(
    Completer<({CapturedPhoto photo, String previewUrl})?>? c,
    ({CapturedPhoto photo, String previewUrl})? value,
  ) {
    if (c != null && !c.isCompleted) c.complete(value);
  }

  void _failFinalize(
    Completer<({CapturedPhoto photo, String previewUrl})?>? c,
    Object err,
    StackTrace st,
  ) {
    recordHandledError('media.web_vid_finalize', err, st);
    _completeStopSafe(c, null);
  }

  Future<({CapturedPhoto photo, String previewUrl})?> _buildRecordedVideo(web.MediaRecorder rec) async {
    final rawMime = (rec.mimeType.isNotEmpty ? rec.mimeType : _selectedMime).split(';').first.trim();
    final mime = rawMime.startsWith('video/') ? rawMime : 'video/webm';
    final jsParts = <JSAny>[for (final chunk in _chunks) chunk];
    final blob = web.Blob(jsParts.toJS, web.BlobPropertyBag(type: mime));
    final arrayBuf = await blob.arrayBuffer().toDart;
    final bytes = arrayBuf.toDart.asUint8List();
    if (bytes.isEmpty) return null;
    final detectedMime = detectCapturedVideoMimeType(bytes) ?? mime;
    final ext = detectedMime.contains('mp4') ? 'mp4' : 'webm';
    final elapsed = _startedAt != null
        ? (DateTime.now().difference(_startedAt!).inMilliseconds / 1000.0).clamp(1.0, 60.0)
        : 1.0;
    final previewUrl = web.URL.createObjectURL(blob);
    final item = CapturedPhoto(
      path: previewUrl,
      fileName: 'video_${DateTime.now().millisecondsSinceEpoch}.$ext',
      bytes: bytes,
      base64Data: base64Encode(bytes),
      mimeType: detectedMime,
      kind: CapturedMediaKind.video,
      durationSeconds: elapsed,
      trimStartSeconds: 0.0,
      trimEndSeconds: elapsed,
    );
    return (photo: item, previewUrl: previewUrl);
  }

  Future<void> _finalizeStop(web.MediaRecorder rec) async {
    final c = _stopCompleter;
    try {
      _completeStopSafe(c, await _buildRecordedVideo(rec));
    } on web.DOMException catch (err, st) {
      _failFinalize(c, err, st);
    } on Exception catch (err, st) {
      _failFinalize(c, err, st);
    } on Error catch (err, st) {
      _failFinalize(c, err, st);
    } finally {
      _recorder = null;
      _chunks.clear();
    }
  }

  void dispose() {
    if (_recorder != null && _recorder!.state != 'inactive') {
      try { _recorder!.stop(); }
      on web.DOMException catch (err) { ignoreExpectedCleanup('media.web_vid_dispose', err); }
      on Exception catch (err) { ignoreExpectedCleanup('media.web_vid_dispose', err); }
    }
    _recorder = null;
    _chunks.clear();
  }
}
