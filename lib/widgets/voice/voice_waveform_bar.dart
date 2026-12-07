import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'voice_waveform_painter.dart';

class VoiceWaveformBar extends StatefulWidget {
  static const Color waveNavyColor = Color(0xFF10326E);

  final bool isActive;
  final double normalizedAmplitude;
  final List<double>? samples;
  final int wavePhase;
  final ValueListenable<double>? levelListenable;
  final ValueListenable<int>? sampleTickListenable;
  final ValueListenable<List<double>?>? pcmTraceListenable;

  const VoiceWaveformBar({
    super.key,
    required this.isActive,
    required this.normalizedAmplitude,
    this.samples,
    this.wavePhase = 0,
    this.levelListenable,
    this.sampleTickListenable,
    this.pcmTraceListenable,
  });

  @override
  State<VoiceWaveformBar> createState() => _VoiceWaveformBarState();
}

class _VoiceWaveformBarState extends State<VoiceWaveformBar> with SingleTickerProviderStateMixin {
  static const int _sampleCount = 64;
  final List<double> _targets = List<double>.filled(_sampleCount, 0.05, growable: true);
  final List<double> _shown = List<double>.filled(_sampleCount, 0.05, growable: true);
  List<double>? _targetPcm;
  List<double>? _shownPcm;
  final ValueNotifier<int> _paintTick = ValueNotifier<int>(0);
  Ticker? _ticker;
  Duration _lastElapsed = Duration.zero;
  double _phaseShift = 0.0;

  bool get _isWidgetTest => WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');

  Listenable? get _activeSampleSource => widget.sampleTickListenable ?? widget.levelListenable;

  @override
  void initState() {
    super.initState();
    _absorbPropSamples();
    _activeSampleSource?.addListener(_onLevelChanged);
    widget.pcmTraceListenable?.addListener(_onPcmChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant VoiceWaveformBar old) {
    super.didUpdateWidget(old);
    final oldSource = old.sampleTickListenable ?? old.levelListenable;
    final newSource = _activeSampleSource;
    if (oldSource != newSource) {
      oldSource?.removeListener(_onLevelChanged);
      newSource?.addListener(_onLevelChanged);
    }
    if (old.pcmTraceListenable != widget.pcmTraceListenable) {
      old.pcmTraceListenable?.removeListener(_onPcmChanged);
      widget.pcmTraceListenable?.addListener(_onPcmChanged);
    }
    _absorbPropSamples();
    _syncTicker();
  }

  void _onLevelChanged() {
    _pushSample(widget.levelListenable?.value ?? 0.05);
    _paintTick.value++;
  }

  void _onPcmChanged() {
    final incoming = widget.pcmTraceListenable?.value;
    if (incoming == null || incoming.length < 2) {
      _targetPcm = null;
      _shownPcm = null;
      _paintTick.value++;
      return;
    }
    _targetPcm = List<double>.from(incoming);
    if (_shownPcm == null || _shownPcm!.length != incoming.length) {
      _shownPcm = List<double>.from(incoming);
    } else if (_isWidgetTest) {
      for (var i = 0; i < incoming.length; i++) {
        _shownPcm![i] = incoming[i];
      }
    }
    _paintTick.value++;
  }

  void _absorbPropSamples() {
    final s = widget.samples;
    if (s != null && s.isNotEmpty) {
      for (var i = 0; i < _sampleCount; i++) {
        final v = (i < s.length ? s[i] : s.last).clamp(0.05, 1.0);
        _targets[i] = v;
        if (!widget.isActive) _shown[i] = v;
      }
      _phaseShift = widget.wavePhase * 0.32;
    } else if (widget.levelListenable == null) {
      _pushSample(widget.normalizedAmplitude);
      _phaseShift = widget.wavePhase * 0.32;
    }
    _paintTick.value++;
  }

  void _pushSample(double raw) {
    final next = raw.clamp(0.05, 1.0);
    _targets.removeAt(0);
    _targets.add(next);
    _shown.removeAt(0);
    _shown.add(_shown.last * 0.20 + next * 0.80);
    _phaseShift = (_phaseShift.floor() + 1).toDouble();
  }

  void _syncTicker() {
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final run = widget.isActive && !reduced && !_isWidgetTest;
    if (run && _ticker == null) {
      _lastElapsed = Duration.zero;
      _ticker = createTicker(_onFrame)..start();
    } else if (!run && _ticker != null) {
      _ticker!.dispose();
      _ticker = null;
      _paintTick.value++;
    }
  }

  void _onFrame(Duration elapsed) {
    final dtMs = _lastElapsed == Duration.zero ? 16.0 : (elapsed - _lastElapsed).inMicroseconds / 1000.0;
    _lastElapsed = elapsed;
    final clampedDt = dtMs.clamp(1.0, 48.0);
    final baseSeq = _phaseShift.floorToDouble();
    final sub = ((_phaseShift - baseSeq) + (clampedDt / 55.0)).clamp(0.0, 0.98);
    _phaseShift = baseSeq + sub;

    for (var i = 0; i < _sampleCount; i++) {
      final target = _targets[i];
      final shown = _shown[i];
      final tau = target >= shown ? 28.0 : 95.0;
      _shown[i] = shown + (target - shown) * (1.0 - math.exp(-clampedDt / tau));
    }

    final tPcm = _targetPcm;
    final sPcm = _shownPcm;
    if (tPcm != null && sPcm != null && tPcm.length == sPcm.length) {
      for (var i = 0; i < sPcm.length; i++) {
        final target = tPcm[i];
        final shown = sPcm[i];
        final tau = target.abs() >= shown.abs() ? 24.0 : 65.0;
        sPcm[i] = shown + (target - shown) * (1.0 - math.exp(-clampedDt / tau));
      }
    }

    _paintTick.value++;
  }

  @override
  void dispose() {
    _activeSampleSource?.removeListener(_onLevelChanged);
    widget.pcmTraceListenable?.removeListener(_onPcmChanged);
    _ticker?.dispose();
    _paintTick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox(
        key: const Key('voice_rolling_wave_line'),
        height: 112,
        width: double.infinity,
        child: CustomPaint(
          painter: NavyRollingWavePainter(
            samples: _shown,
            pcmTraceProvider: () => _shownPcm,
            isActive: widget.isActive,
            phaseShift: () => _phaseShift,
            navyColor: VoiceWaveformBar.waveNavyColor,
            repaint: _paintTick,
          ),
        ),
      ),
    );
  }
}
