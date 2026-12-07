import 'dart:math' as math;

/// Linear-domain acoustic loudness normalizer for live voice waveforms.
/// Avoids log-dB double compression so silence stays flat while whisper, normal,
/// and loud speech produce clearly distinct visual heights.
class VoiceAmplitudeNormalizer {
  static const double minLevel = 0.05;
  static const double _initialFloorLinear = 0.006;
  static const double _minFloorLinear = 0.002;
  static const double _maxFloorLinear = 0.025;
  static const double _baseCeilingLinear = 0.36;
  static const double _maxCeilingLinear = 0.85;

  double _noiseFloor = _initialFloorLinear;
  double _dynamicCeiling = _baseCeilingLinear;
  double _smoothedLevel = minLevel;

  double get noiseFloorLinear => _noiseFloor;
  double get dynamicCeilingLinear => _dynamicCeiling;
  double get currentLevel => _smoothedLevel;

  void reset() {
    _noiseFloor = _initialFloorLinear;
    _dynamicCeiling = _baseCeilingLinear;
    _smoothedLevel = minLevel;
  }

  /// Normalizes a raw linear amplitude (`0.0..1.0`) into `0.05..1.0`.
  double normalizeLinear(double rawLinear) {
    final amp = rawLinear.isFinite ? rawLinear.clamp(0.0, 1.0) : 0.0;

    if (amp < _noiseFloor) {
      _noiseFloor = (_noiseFloor * 0.82 + amp * 0.18).clamp(_minFloorLinear, _maxFloorLinear);
    } else if (amp <= _noiseFloor * 2.2) {
      _noiseFloor = (_noiseFloor * 0.985 + amp * 0.015).clamp(_minFloorLinear, _maxFloorLinear);
    }

    final gateThreshold = _noiseFloor * 1.45;
    final clean = math.max(0.0, amp - gateThreshold);

    if (clean > _dynamicCeiling) {
      _dynamicCeiling = (_dynamicCeiling * 0.72 + clean * 0.28).clamp(_baseCeilingLinear, _maxCeilingLinear);
    } else {
      _dynamicCeiling = (_dynamicCeiling * 0.992 + _baseCeilingLinear * 0.008).clamp(_baseCeilingLinear, _maxCeilingLinear);
    }

    final double target;
    if (clean <= 1e-4) {
      target = minLevel;
    } else {
      final ratio = (clean / _dynamicCeiling).clamp(0.0, 1.0);
      final shaped = math.pow(ratio, 0.88).toDouble();
      target = (minLevel + shaped * (1.0 - minLevel)).clamp(minLevel, 1.0);
    }

    final alpha = target >= _smoothedLevel ? 0.82 : 0.42;
    _smoothedLevel = (_smoothedLevel + (target - _smoothedLevel) * alpha).clamp(minLevel, 1.0);
    return _smoothedLevel;
  }

  /// Normalizes a native microphone dBFS reading (`-160..0`) via linear amplitude conversion.
  double normalizeDb(double rawDb) {
    if (!rawDb.isFinite || rawDb <= -90.0) return normalizeLinear(0.0);
    final clampedDb = rawDb.clamp(-90.0, 0.0);
    final linear = math.pow(10.0, clampedDb / 20.0).toDouble();
    return normalizeLinear(linear);
  }

  /// Normalizes a frame of signed PCM samples (`-1.0..1.0`) using blended RMS + peak energy.
  double normalizePcmFrame(List<double> samples) {
    if (samples.isEmpty) return normalizeLinear(0.0);
    var sumSq = 0.0;
    var peak = 0.0;
    for (var i = 0; i < samples.length; i++) {
      final s = samples[i];
      if (!s.isFinite) continue;
      final absS = s.abs();
      sumSq += s * s;
      if (absS > peak) peak = absS;
    }
    final rms = math.sqrt(sumSq / samples.length);
    final effective = rms * 0.60 + peak * 0.40;
    return normalizeLinear(effective);
  }
}
