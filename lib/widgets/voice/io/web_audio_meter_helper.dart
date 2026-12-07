import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;

// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../../../services/app_error_logger.dart';
import '../voice_amplitude_normalizer.dart';

class WebAudioLiveSample {
  final double level;
  final List<double> pcmTrace;
  const WebAudioLiveSample(this.level, this.pcmTrace);
}

/// Real-time Web Audio microphone meter producing calibrated loudness and live signed PCM trace.
class WebAudioMeter {
  static const int tracePoints = 64;
  static web.AudioContext? _primedCtx;

  web.AudioContext? _audioCtx;
  web.AnalyserNode? _analyser;
  web.MediaStreamAudioSourceNode? _source;
  web.BiquadFilterNode? _highPass;
  web.GainNode? _silentSink;
  JSFloat32Array? _timeBuf;
  JSUint8Array? _byteBuf;
  int _fftLen = 0;
  final VoiceAmplitudeNormalizer _normalizer = VoiceAmplitudeNormalizer();

  /// Must be called synchronously inside a user tap/click before async getUserMedia
  /// so Chromium does not leave the AudioContext suspended with zeroed samples.
  static void primeSharedContext() {
    try {
      final existing = _primedCtx;
      if (existing != null && existing.state != 'closed') {
        if (existing.state == 'suspended') {
          unawaited(existing.resume().toDart.then((_) {}, onError: (_) {}));
        }
        return;
      }
      final ctx = web.AudioContext();
      if (ctx.state == 'suspended') {
        unawaited(ctx.resume().toDart.then((_) {}, onError: (_) {}));
      }
      _primedCtx = ctx;
    } on Object catch (err) {
      ignoreExpectedCleanup('voice.meter_prime', err);
    }
  }

  void primeFromUserGesture() => primeSharedContext();

  Future<void> attach(web.MediaStream stream) async {
    await dispose();
    _normalizer.reset();
    final primed = _primedCtx;
    _primedCtx = null;
    final ctx = (primed != null && primed.state != 'closed') ? primed : web.AudioContext();
    if (ctx.state == 'suspended') {
      try {
        await ctx.resume().toDart.timeout(const Duration(milliseconds: 250));
      } on Object catch (err) {
        ignoreExpectedCleanup('voice.meter_resume', err);
      }
    }

    // Direct uncompressed path: high-pass removes DC/hum without altering vocal dynamics.
    final src = ctx.createMediaStreamSource(stream);
    final hp = ctx.createBiquadFilter()
      ..type = 'highpass'
      ..frequency.value = 85
      ..Q.value = 0.707;
    final analyser = ctx.createAnalyser()
      ..fftSize = 2048
      ..smoothingTimeConstant = 0.12;
    final sink = ctx.createGain()..gain.value = 0.0;

    src.connect(hp);
    hp.connect(analyser);
    analyser.connect(sink);
    sink.connect(ctx.destination);

    _fftLen = analyser.fftSize;
    _timeBuf = JSFloat32Array.withLength(_fftLen);
    _byteBuf = JSUint8Array.withLength(_fftLen);
    _audioCtx = ctx;
    _source = src;
    _highPass = hp;
    _analyser = analyser;
    _silentSink = sink;
  }

  WebAudioLiveSample sampleLiveFrame() {
    final ctx = _audioCtx;
    if (ctx != null && ctx.state == 'suspended') {
      unawaited(ctx.resume().toDart.then((_) {}, onError: (_) {}));
    }
    final a = _analyser;
    final tBuf = _timeBuf;
    final bBuf = _byteBuf;
    if (a == null || tBuf == null || _fftLen <= 0) {
      return WebAudioLiveSample(VoiceAmplitudeNormalizer.minLevel, List<double>.filled(tracePoints, 0.0));
    }

    a.getFloatTimeDomainData(tBuf);
    final floatView = tBuf.toDart;
    var hasSignal = false;
    final frame = List<double>.filled(floatView.length, 0.0);
    for (var i = 0; i < floatView.length; i++) {
      final v = floatView[i].toDouble();
      frame[i] = v;
      if (v != 0.0) hasSignal = true;
    }

    if (!hasSignal && bBuf != null) {
      a.getByteTimeDomainData(bBuf);
      final byteView = bBuf.toDart;
      for (var i = 0; i < byteView.length && i < frame.length; i++) {
        frame[i] = (byteView[i] - 128) / 128.0;
      }
    }

    final level = _normalizer.normalizePcmFrame(frame);
    final trace = _extractZeroCrossingTrace(frame, level);
    return WebAudioLiveSample(level, trace);
  }

  double sampleNormalized() => sampleLiveFrame().level;

  List<double> _extractZeroCrossingTrace(List<double> frame, double level) {
    final out = List<double>.filled(tracePoints, 0.0);
    if (level <= VoiceAmplitudeNormalizer.minLevel + 0.015 || frame.length < tracePoints) {
      return out;
    }

    final windowLen = math.min(1024, frame.length);
    final maxStart = math.max(1, frame.length - windowLen);
    var start = 0;
    for (var i = 1; i < maxStart; i++) {
      if (frame[i - 1] <= 0.0 && frame[i] > 0.0) {
        start = i;
        break;
      }
    }

    final rawTrace = List<double>.filled(tracePoints, 0.0);
    var tracePeak = 0.0;
    for (var i = 0; i < tracePoints; i++) {
      final segStart = start + ((i * windowLen) ~/ tracePoints);
      final segEnd = math.min(frame.length, start + (((i + 1) * windowLen) ~/ tracePoints));
      var best = 0.0;
      for (var j = segStart; j < segEnd; j++) {
        final v = frame[j];
        if (v.abs() > best.abs()) best = v;
      }
      rawTrace[i] = best;
      if (best.abs() > tracePeak) tracePeak = best.abs();
    }

    if (tracePeak <= 1e-4) return out;
    final visualSpan = ((level - VoiceAmplitudeNormalizer.minLevel) / (1.0 - VoiceAmplitudeNormalizer.minLevel)).clamp(0.0, 1.0);
    for (var i = 0; i < tracePoints; i++) {
      out[i] = ((rawTrace[i] / tracePeak) * visualSpan).clamp(-1.0, 1.0);
    }
    return out;
  }

  Future<void> dispose() async {
    _source?.disconnect();
    _source = null;
    _highPass?.disconnect();
    _highPass = null;
    _analyser?.disconnect();
    _analyser = null;
    _silentSink?.disconnect();
    _silentSink = null;
    _timeBuf = null;
    _byteBuf = null;
    _fftLen = 0;
    final ctx = _audioCtx;
    _audioCtx = null;
    if (ctx != null && ctx.state != 'closed') {
      try {
        await ctx.close().toDart;
      } on Object catch (err) {
        ignoreExpectedCleanup('voice.meter_close', err);
      }
    }
  }
}
