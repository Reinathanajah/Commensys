import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import '../app_error_logger.dart';

/// Decodes real compressed audio bytes (WebM/Opus, MP4/AAC, WAV) via Web Audio API `decodeAudioData`
/// into [barCount] true acoustic RMS/peak bar heights in `[4.0, 22.0]`.
Future<List<double>?> decodeWebAudioPcmBars(Uint8List bytes, {int barCount = 48}) async {
  if (bytes.length < 32 || barCount <= 0) return null;
  web.AudioContext? ctx;
  try {
    ctx = web.AudioContext();
    final copy = Uint8List.fromList(bytes);
    final decoded = await ctx.decodeAudioData(copy.buffer.toJS).toDart;
    if (decoded.numberOfChannels <= 0 || decoded.length <= 0) return null;
    final pcm = decoded.getChannelData(0).toDart;
    if (pcm.isEmpty) return null;

    final rawBuckets = List<double>.filled(barCount, 0.0);
    var maxEnergy = 0.0;
    for (var b = 0; b < barCount; b++) {
      final start = ((b * pcm.length) / barCount).floor().clamp(0, pcm.length - 1);
      final end = (((b + 1) * pcm.length) / barCount).ceil().clamp(start + 1, pcm.length);
      var sumSq = 0.0;
      var peak = 0.0;
      final step = math.max(1, (end - start) ~/ 256);
      var count = 0;
      for (var i = start; i < end; i += step) {
        final s = pcm[i].abs();
        sumSq += s * s;
        if (s > peak) peak = s;
        count++;
      }
      final rms = count > 0 ? math.sqrt(sumSq / count) : 0.0;
      final energy = rms * 0.72 + peak * 0.28;
      rawBuckets[b] = energy;
      if (energy > maxEnergy) maxEnergy = energy;
    }
    if (maxEnergy <= 1e-4) {
      return List<double>.filled(barCount, 4.0);
    }
    final floor = math.min(0.012, maxEnergy * 0.14);
    final span = math.max(1e-4, maxEnergy - floor);
    return List<double>.generate(barCount, (i) {
      final norm = ((rawBuckets[i] - floor) / span).clamp(0.0, 1.0);
      return (4.0 + math.pow(norm, 0.76) * 18.0).clamp(4.0, 22.0);
    });
  } on web.DOMException catch (err) {
    ignoreExpectedCleanup('audio.web_decode_pcm', err);
    return null;
  } on Exception catch (err, st) {
    recordHandledError('audio.web_decode_pcm', err, st);
    return null;
  } on Error catch (err, st) {
    recordHandledError('audio.web_decode_pcm', err, st);
    return null;
  } finally {
    if (ctx != null && ctx.state != 'closed') {
      try { await ctx.close().toDart; }
      on web.DOMException catch (err) { ignoreExpectedCleanup('audio.web_ctx_close', err); }
      on Exception catch (err) { ignoreExpectedCleanup('audio.web_ctx_close', err); }
    }
  }
}
