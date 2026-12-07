import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../app_error_logger.dart';
import 'voice_waveform_decoder_stub.dart'
    if (dart.library.js_interop) 'voice_waveform_decoder_web.dart';

/// Resamples live microphone amplitude readings (`0.0..1.0`) into [count] bar heights (`4.0..22.0`).
List<double> resampleMicrophoneAmplitudesToBars(List<double> samples, {int count = 48}) {
  if (samples.isEmpty) return List<double>.filled(count, 4.0);
  var peak = 0.05;
  for (final s in samples) { if (s.isFinite && s > peak) peak = s; }
  final effSpan = math.max(0.12, peak - 0.05);
  return List<double>.generate(count, (i) {
    final start = ((i * samples.length) / count).floor().clamp(0, samples.length - 1);
    final end = (((i + 1) * samples.length) / count).ceil().clamp(start + 1, samples.length);
    var sum = 0.0, localMax = 0.0;
    for (var j = start; j < end; j++) {
      final v = samples[j].isFinite ? samples[j].clamp(0.05, 1.0) : 0.05;
      sum += v; if (v > localMax) localMax = v;
    }
    final blended = (sum / (end - start)) * 0.65 + localMax * 0.35;
    final norm = ((blended - 0.05) / effSpan).clamp(0.0, 1.0);
    return (4.0 + math.pow(norm, 0.78) * 18.0).clamp(4.0, 22.0);
  });
}

/// Extracts a 48-bucket acoustic frame energy envelope directly from encoded audio bytes.
List<double> extractAudioByteEnvelopeBars(Uint8List bytes, {int count = 48}) {
  if (bytes.isEmpty) return List<double>.filled(count, 4.0);
  final headerSkip = bytes.length > 256 ? math.min(128, bytes.length ~/ 6) : 0;
  final payloadLen = math.max(1, bytes.length - headerSkip);
  final energies = List<double>.filled(count, 0.0);
  var maxE = 0.0, minE = double.infinity;
  for (var b = 0; b < count; b++) {
    final s = headerSkip + ((b * payloadLen) ~/ count);
    final e = math.min(bytes.length, headerSkip + (((b + 1) * payloadLen) ~/ count));
    if (e <= s) continue;
    var diffSum = 0.0, prev = bytes[s];
    for (var i = s + 1; i < e; i++) {
      final cur = bytes[i];
      diffSum += (cur - prev).abs();
      prev = cur;
    }
    final avgDiff = (e - s) > 1 ? diffSum / (e - s - 1) : (bytes[s] - 128).abs().toDouble();
    energies[b] = avgDiff;
    if (avgDiff > maxE) maxE = avgDiff;
    if (avgDiff < minE) minE = avgDiff;
  }
  final span = maxE - minE;
  if (!span.isFinite || span <= 1e-3) {
    return List<double>.filled(count, (4.0 + (maxE / 128.0).clamp(0.0, 1.0) * 14.0).clamp(4.0, 22.0));
  }
  return List<double>.generate(count, (i) => (4.0 + math.pow(((energies[i] - minE) / span).clamp(0.0, 1.0), 0.82) * 18.0).clamp(4.0, 22.0));
}

/// Global registry mapping recorded and fetched voice notes to their real acoustic waveform bars.
class VoiceWaveformRegistry extends ChangeNotifier {
  static final VoiceWaveformRegistry instance = VoiceWaveformRegistry();

  final Map<String, List<double>> _barsByKey = <String, List<double>>{};
  final Set<String> _inFlight = <String>{};
  List<double>? _latestRecordedBars;

  static String _dataSignature(String rawBase64) {
    final clean = rawBase64.trim();
    if (clean.isEmpty) return '';
    final head = clean.length > 32 ? clean.substring(0, 32) : clean, tail = clean.length > 32 ? clean.substring(clean.length - 24) : '';
    return 'b64:${clean.length}:$head:$tail';
  }

  void registerRecordedAudio({required String base64Data, required List<double> micSamples, int count = 48}) {
    final bars = micSamples.isNotEmpty ? resampleMicrophoneAmplitudesToBars(micSamples, count: count) : _barsFromBase64Sync(base64Data, count: count);
    _latestRecordedBars = bars;
    final sig = _dataSignature(base64Data);
    if (sig.isNotEmpty) _barsByKey[sig] = bars;
    _decodeBase64PcmAsync(sig, base64Data, count: count);
    notifyListeners();
  }

  List<double>? lookup({required String voiceId, String? voiceUrl, int count = 48}) {
    if (voiceId.isNotEmpty && _barsByKey.containsKey(voiceId)) return _barsByKey[voiceId];
    final url = (voiceUrl ?? '').trim();
    if (url.isNotEmpty && _barsByKey.containsKey(url)) return _barsByKey[url];
    if (url.startsWith('data:')) {
      final comma = url.indexOf(',');
      if (comma > 0) {
        final b64 = url.substring(comma + 1), sig = _dataSignature(b64);
        if (_barsByKey.containsKey(sig)) return _barsByKey[sig];
        final syncBars = _barsFromBase64Sync(b64, count: count);
        _barsByKey[sig] = syncBars;
        if (voiceId.isNotEmpty) _barsByKey[voiceId] = syncBars;
        _decodeBase64PcmAsync(sig, b64, aliasKey: voiceId, count: count);
        return syncBars;
      }
    }
    if (url.startsWith('http://') || url.startsWith('https://')) _fetchAndDecodeUrlAsync(url, aliasKey: voiceId, count: count);
    if (_latestRecordedBars != null && (voiceId.startsWith('draft-') || voiceId.startsWith('drawer-'))) return _latestRecordedBars;
    return null;
  }

  List<double> _barsFromBase64Sync(String b64, {int count = 48}) {
    try { return extractAudioByteEnvelopeBars(base64Decode(b64), count: count); }
    on FormatException catch (err) {
      ignoreExpectedCleanup('audio.waveform_b64', err);
      return List<double>.filled(count, 4.0);
    }
  }

  void _storeBars(String key, List<double> bars, {String? aliasKey, bool markLatest = false}) {
    _barsByKey[key] = bars;
    if (aliasKey != null && aliasKey.isNotEmpty) _barsByKey[aliasKey] = bars;
    if (markLatest) _latestRecordedBars = bars;
    notifyListeners();
  }

  void _decodeBase64PcmAsync(String key, String b64, {String? aliasKey, int count = 48}) {
    if (key.isEmpty || _inFlight.contains(key)) return;
    _inFlight.add(key);
    unawaited(() async {
      try {
        final pcmBars = await decodeWebAudioPcmBars(base64Decode(b64), barCount: count);
        if (pcmBars != null && pcmBars.isNotEmpty) _storeBars(key, pcmBars, aliasKey: aliasKey, markLatest: true);
      } on Exception catch (err, st) { recordHandledError('audio.waveform_pcm_b64', err, st); }
      finally { _inFlight.remove(key); }
    }());
  }

  void _fetchAndDecodeUrlAsync(String url, {String? aliasKey, int count = 48}) {
    if (!kIsWeb || _inFlight.contains(url)) return;
    _inFlight.add(url);
    unawaited(() async {
      try {
        final uri = Uri.tryParse(url);
        if (uri == null) return;
        final resp = await http.get(uri);
        if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return;
        _storeBars(url, extractAudioByteEnvelopeBars(resp.bodyBytes, count: count), aliasKey: aliasKey);
        final pcmBars = await decodeWebAudioPcmBars(resp.bodyBytes, barCount: count);
        if (pcmBars != null && pcmBars.isNotEmpty) _storeBars(url, pcmBars, aliasKey: aliasKey);
      } on Exception catch (err, st) { recordHandledError('audio.waveform_fetch', err, st); } finally { _inFlight.remove(url); }
    }());
  }
}
