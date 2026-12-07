import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_error_logger.dart';
import '../config/startup_timeout.dart';
import '../config/web_instance_scope.dart';

class DevicePoolIdentity {
  final String deviceId;
  final String clientSurface;
  final String devicePlatform;

  const DevicePoolIdentity({
    required this.deviceId,
    required this.clientSurface,
    required this.devicePlatform,
  });
}

/// Synchronous, PII-free per-device identity resolver with per-instance web isolation.
class DeviceIdentityHelper {
  static const String _prefsKey = 'commencys_device_pool_id_v1';
  static DevicePoolIdentity? _cached;

  static String resolveClientSurface() => kIsWeb ? 'volunteer_web' : 'flutter_app';

  static String resolveDevicePlatform() => kIsWeb ? 'web' : defaultTargetPlatform.name.toLowerCase();

  static String effectiveStorageKey({Uri? uri}) => scopedStorageKey(_prefsKey, uri: uri);

  static String _randomHexSuffix() {
    final rng = Random.secure();
    final bytes = List<int>.generate(4, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Returns an immediate in-memory stable ID without blocking FakeAsync or cold sockets.
  static DevicePoolIdentity currentSync({Uri? uri}) {
    if (_cached != null) return _cached!;
    final platform = resolveDevicePlatform();
    final tag = resolveWebInstanceTag(uri: uri);
    final suffix = tag.isEmpty ? _randomHexSuffix() : '${tag}_${_randomHexSuffix()}';
    _cached = DevicePoolIdentity(
      deviceId: 'dev_${platform}_$suffix',
      clientSurface: resolveClientSurface(),
      devicePlatform: platform,
    );
    return _cached!;
  }

  /// Hydrates durable per-install/per-instance ID; keeps bare multi-tab Web IDs per-tab unique.
  static Future<void> warmPersistentIdentity({Uri? uri}) async {
    final current = currentSync(uri: uri);
    if (isTestBindingRuntime) return;
    final tag = resolveWebInstanceTag(uri: uri);
    if (kIsWeb && tag.isEmpty) return;
    final key = effectiveStorageKey(uri: uri);
    try {
      final prefs = await runWithStartupTimeout(
        SharedPreferences.getInstance(),
        const Duration(milliseconds: 300),
      );
      final existing = prefs.getString(key)?.trim();
      if (existing != null && existing.isNotEmpty) {
        _cached = DevicePoolIdentity(
          deviceId: existing,
          clientSurface: current.clientSurface,
          devicePlatform: current.devicePlatform,
        );
      } else {
        await prefs.setString(key, current.deviceId);
      }
    } on MissingPluginException {
      // Headless tests use deterministic volatile identity without native prefs.
    } on Exception catch (err) {
      recordHandledError('DeviceId.prefs', err);
    }
  }

  static void resetForTest() {
    _cached = null;
  }
}
