import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

enum LocationAccess { ready, denied, deniedForever, serviceDisabled }

class LocationService {
  static const _channel = MethodChannel('com.commencys.app/location');

  Future<LocationPermission> permissionStatus() async {
    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android) {
      try {
        if (await _channel.invokeMethod<bool>('isPermanentlyDenied') == true) {
          return LocationPermission.deniedForever;
        }
      } on MissingPluginException {
        // Graceful fallback when native Android channel is unavailable (e.g. macOS/tests).
      }
    }
    return permission;
  }

  Future<bool> serviceEnabled() => Geolocator.isLocationServiceEnabled();

  Future<LocationAccess> checkAccess() async {
    return _accessFor(await permissionStatus());
  }

  Future<LocationAccess> ensurePermission() async {
    var permission = await permissionStatus();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        try {
          await _channel.invokeMethod<void>('markRequested');
        } on MissingPluginException {
          // Graceful fallback on non-Android surfaces.
        }
      }
      if (permission == LocationPermission.denied) {
        permission = await permissionStatus();
      }
    }
    return _accessFor(permission);
  }

  Future<LocationAccess> _accessFor(LocationPermission permission) async {
    if (permission == LocationPermission.deniedForever) {
      return LocationAccess.deniedForever;
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.unableToDetermine) {
      return LocationAccess.denied;
    }
    if (!await serviceEnabled()) return LocationAccess.serviceDisabled;
    return LocationAccess.ready;
  }

  Future<Position> currentPosition() => Geolocator.getCurrentPosition(
    desiredAccuracy: LocationAccuracy.high,
    timeLimit: const Duration(seconds: 15),
  );

  Stream<Position> watchPositionStream({
    LocationAccuracy accuracy = LocationAccuracy.high,
    int distanceFilterM = 5,
  }) =>
      Geolocator.getPositionStream(
        locationSettings: LocationSettings(
          accuracy: accuracy,
          distanceFilter: distanceFilterM,
        ),
      );

  Future<bool> openAppSettings() => Geolocator.openAppSettings();

  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();
}
