import 'dart:async';

import 'package:flutter/foundation.dart';

import 'call_models.dart';
import 'call_signaling_controller.dart';

class CallActiveSessionController extends ChangeNotifier {
  final CallSignalingController signaling;
  Timer? _durationTimer;
  int _elapsedSeconds = 0;
  int _flipCount = 0;
  bool _busyMute = false;
  bool _busyCam = false;
  bool _busyFlip = false;

  CallActiveSessionController(this.signaling) {
    signaling.addListener(_syncTimer);
    _syncTimer();
  }

  int get elapsedSeconds => _elapsedSeconds;
  int get flipCount => _flipCount;
  bool get isMuted => signaling.rtc.isMuted;
  bool get isCamEnabled => signaling.rtc.isCamEnabled;
  bool get isSpeakerOn => signaling.rtc.isSpeakerOn;
  bool get isRemoteCamEnabled => signaling.rtc.isRemoteCamEnabled;
  bool get hasMultipleCameras => signaling.rtc.hasMultipleCameras;
  bool get isFrontCamera => signaling.rtc.isFrontCamera;

  String get formattedDuration {
    final m = (_elapsedSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (_elapsedSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String get safetyCode {
    final s = signaling.activeCall;
    if (s == null) return '';
    return formatCallSafetyCode(signaling.currentUserId, s.peerUserId, s.callId);
  }

  void _syncTimer() {
    if (signaling.phase == CallPhase.active) {
      if (_durationTimer == null) {
        _elapsedSeconds = 0;
        _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          _elapsedSeconds++;
          notifyListeners();
        });
      }
    } else {
      _durationTimer?.cancel();
      _durationTimer = null;
      _elapsedSeconds = 0;
    }
    notifyListeners();
  }

  Future<void> toggleMute() async {
    if (_busyMute) return;
    _busyMute = true;
    try {
      await signaling.rtc.setMicMuted(!signaling.rtc.isMuted);
      notifyListeners();
    } finally {
      _busyMute = false;
    }
  }

  Future<void> toggleCamera() async {
    if (_busyCam) return;
    _busyCam = true;
    try {
      final turningOn = !signaling.rtc.isCamEnabled;
      final needsReneg = !signaling.rtc.isInLiveKitRoom && turningOn && !signaling.rtc.hasPublishedVideoTrack;
      if (signaling.activeCall?.mediaMode != CallMediaMode.video || needsReneg) {
        await signaling.upgradeVoiceToVideo();
        notifyListeners();
        return;
      }
      final ok = await signaling.rtc.setCamEnabled(turningOn);
      notifyListeners();
      unawaited(signaling.notifyCamState(ok));
    } finally {
      _busyCam = false;
    }
  }

  Future<void> upgradeToVideo() async {
    if (_busyCam) return;
    _busyCam = true;
    try {
      await signaling.upgradeVoiceToVideo();
      notifyListeners();
    } finally {
      _busyCam = false;
    }
  }

  Future<void> flipCamera() async {
    if (_busyFlip || _busyCam || !signaling.rtc.isCamEnabled) return;
    _busyFlip = true;
    _flipCount++;
    notifyListeners();
    try {
      await signaling.rtc.flipCamera();
    } finally {
      _busyFlip = false;
      notifyListeners();
    }
  }

  Future<void> toggleSpeaker() async {
    await signaling.rtc.setSpeakerphone(!signaling.rtc.isSpeakerOn);
    notifyListeners();
  }

  @override
  void dispose() {
    signaling.removeListener(_syncTimer);
    _durationTimer?.cancel();
    super.dispose();
  }
}
