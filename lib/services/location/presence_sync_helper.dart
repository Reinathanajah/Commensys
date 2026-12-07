import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../api_client.dart';
import '../auth_session_service.dart';
import '../location_service.dart';
import 'device_identity_helper.dart';
import 'user_presence_pin.dart';

const Distance _presenceDist = Distance();

class GpsAcquisitionSnapshot {
  final LocationAccess access;
  final Position? position;
  const GpsAcquisitionSnapshot(this.access, [this.position]);
}

class PresenceSyncOutcome {
  final bool synced;
  final Duration? suggestedPollInterval;
  const PresenceSyncOutcome({required this.synced, this.suggestedPollInterval});
}

Future<GpsAcquisitionSnapshot> resolveGpsSnapshot(
  LocationService service, {
  required bool requestPermission,
}) async {
  final access = requestPermission ? await service.ensurePermission() : await service.checkAccess();
  if (access != LocationAccess.ready) return GpsAcquisitionSnapshot(access);
  return GpsAcquisitionSnapshot(access, await service.currentPosition());
}

Future<List<UserPresencePin>> fetchValidPresencePins({
  required ApiClient api,
  required AuthSession session,
}) async {
  final rows = await api.fetchActiveUsers(authorizationHeader: session.authorizationHeader);
  return rows
      .where((row) {
        final lat = row['latitude'], lng = row['longitude'];
        return lat is num && lng is num && lat.toDouble().isFinite && lng.toDouble().isFinite;
      })
      .map(UserPresencePin.fromMap)
      .toList();
}

bool _isValidPresenceInput(AuthSession? session, LatLng? point, String locationSource) {
  if (point == null || session == null || session.accessToken.isEmpty) return false;
  if (!point.latitude.isFinite || !point.longitude.isFinite) return false;
  return locationSource == 'gps' || locationSource == 'manual';
}

bool _shouldThrottlePresence({
  required bool force,
  required bool incidentChanged,
  required String locationSource,
  required double movedM,
  required Duration elapsed,
}) {
  final manualMoved = locationSource == 'manual' && movedM >= 4.0;
  if (force || incidentChanged || manualMoved) return false;
  if (elapsed < const Duration(seconds: 3)) return true;
  return movedM < 4.0 && elapsed < const Duration(seconds: 12);
}

Duration? _parseSuggestedPollInterval(Map<String, dynamic> resp) {
  final advice = resp['tracking_advice'];
  final rawHint = resp['next_poll_after_s'] ?? (advice is Map ? advice['next_poll_after_s'] : null);
  final hintSecs = rawHint is num ? rawHint.toInt().clamp(3, 30) : null;
  return hintSecs != null ? Duration(seconds: hintSecs) : null;
}

/// Pushes multi-device presence with spatial delta hysteresis & heartbeat fallback against flooding.
Future<PresenceSyncOutcome> pushPooledPresenceSnapshot({
  required ApiClient api,
  required AuthSession? session,
  required LatLng? point,
  required String locationSource,
  required DateTime? lastSyncedAt,
  required bool force,
  double? accuracyM,
  double? speedMps,
  double? headingDeg,
  String? activeIncidentId,
  LatLng? lastSyncedPoint,
  String? lastSyncedIncidentId,
}) async {
  if (!_isValidPresenceInput(session, point, locationSource)) {
    return const PresenceSyncOutcome(synced: false);
  }
  final activePoint = point!;
  final activeSession = session!;
  final elapsed = lastSyncedAt == null ? const Duration(minutes: 5) : DateTime.now().difference(lastSyncedAt);
  final incidentChanged = (activeIncidentId ?? '') != (lastSyncedIncidentId ?? '');
  final movedM = lastSyncedPoint == null ? 999.0 : _presenceDist.as(LengthUnit.Meter, lastSyncedPoint, activePoint);
  if (_shouldThrottlePresence(
    force: force,
    incidentChanged: incidentChanged,
    locationSource: locationSource,
    movedM: movedM,
    elapsed: elapsed,
  )) {
    return const PresenceSyncOutcome(synced: false);
  }

  final identity = DeviceIdentityHelper.currentSync();
  final useHeartbeat = !force && !incidentChanged && movedM < 4.0 && elapsed >= const Duration(seconds: 12);
  final resp = useHeartbeat
      ? await api.sendPresenceHeartbeat(
          clientSurface: identity.clientSurface,
          deviceId: identity.deviceId,
          devicePlatform: identity.devicePlatform,
          incidentId: activeIncidentId,
          authorizationHeader: activeSession.authorizationHeader,
        )
      : await api.updatePresenceLocation(
          latitude: activePoint.latitude,
          longitude: activePoint.longitude,
          locationSource: locationSource,
          accuracyM: accuracyM,
          heading: headingDeg,
          speedMps: speedMps,
          incidentId: activeIncidentId,
          clientSurface: identity.clientSurface,
          deviceId: identity.deviceId,
          devicePlatform: identity.devicePlatform,
          authorizationHeader: activeSession.authorizationHeader,
        );
  return PresenceSyncOutcome(synced: true, suggestedPollInterval: _parseSuggestedPollInterval(resp));
}
