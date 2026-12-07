import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../services/app_error_logger.dart';
import 'voice_recorder_session.dart';

class VoiceRecordingTicker {
  final VoiceRecorderSession session;
  final VoidCallback onSecondTick;
  final ValueChanged<double> onAmplitudeTick;
  final bool Function() isActive;

  Timer? _secTimer;
  Timer? _ampTimer;
  int _phaseTick = 0;
  bool _sampling = false;

  VoiceRecordingTicker({
    required this.session,
    required this.onSecondTick,
    required this.onAmplitudeTick,
    required this.isActive,
  });

  int get phaseTick => _phaseTick;

  void start() {
    cancel();
    _secTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (isActive() && session.recordingStarted) onSecondTick();
    });
    _ampTimer = Timer.periodic(const Duration(milliseconds: 50), (_) async {
      if (_sampling || !isActive() || !session.recordingStarted) return;
      _sampling = true;
      _phaseTick = (_phaseTick + 1) % 100000;
      try {
        final amp = await session.sampleAmplitudeNormalized();
        if (isActive()) onAmplitudeTick((amp ?? 0.05).clamp(0.05, 1.0));
      } on Exception catch (e) {
        ignoreExpectedCleanup('VoiceTicker', e);
      } finally {
        _sampling = false;
      }
    });
  }

  void cancel() {
    _secTimer?.cancel();
    _ampTimer?.cancel();
  }
}
