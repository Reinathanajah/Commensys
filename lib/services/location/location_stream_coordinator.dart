import 'dart:async';

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../app_error_logger.dart';

class LocationStreamCoordinator {
  StreamSubscription<Position>? _positionSub;
  Timer? _syncTimer;
  Duration _interval = const Duration(seconds: 12);
  Future<void> Function()? _onPeriodicSync;

  Duration get currentInterval => _interval;

  void start({
    required void Function(Position pos) onPosition,
    required Future<void> Function() onPeriodicSync,
    Duration? interval,
  }) {
    _onPeriodicSync = onPeriodicSync;
    if (interval != null) _interval = _clamp(interval);
    try {
      _positionSub ??= Geolocator.getPositionStream(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: _interval.inSeconds <= 6 ? 4 : 5,
        ),
      ).listen(onPosition, onError: (_) {});
    } on MissingPluginException catch (e) {
      ignoreExpectedCleanup('LocStream', e);
    } on Exception catch (e) {
      recordHandledError('LocStream', e);
    }
    _syncTimer ??= Timer.periodic(_interval, (_) {
      final cb = _onPeriodicSync;
      if (cb != null) unawaited(cb());
    });
  }

  Duration _clamp(Duration raw) {
    final secs = raw.inSeconds.clamp(3, 30);
    return Duration(seconds: secs);
  }

  void setSyncInterval(Duration next, {Future<void> Function()? onPeriodicSync}) {
    if (onPeriodicSync != null) _onPeriodicSync = onPeriodicSync;
    final clamped = _clamp(next);
    if (clamped == _interval && _syncTimer != null) return;
    _interval = clamped;
    if (_onPeriodicSync != null) {
      _syncTimer?.cancel();
      _syncTimer = Timer.periodic(_interval, (_) {
        final cb = _onPeriodicSync;
        if (cb != null) unawaited(cb());
      });
    }
  }

  void stop() {
    _positionSub?.cancel();
    _positionSub = null;
    _syncTimer?.cancel();
    _syncTimer = null;
  }
}
