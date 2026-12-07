import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import '../../models/incident.dart';
import '../../services/app_error_logger.dart';
import '../../services/live_location_controller.dart';
import '../../services/location_service.dart';

/// Computes newly removed incident IDs since the previous coherence snapshot.
Set<String> syncRemovedCoherenceIds(Set<String> seenIds, Iterable<Incident>? recent) {
  final liveIds = recent == null ? const <String>{} : recent.map((e) => e.id).toSet();
  final removedIds = seenIds.difference(liveIds);
  seenIds..clear()..addAll(liveIds);
  return removedIds;
}
typedef MapPositionUpdate = ({
  LocationAccess access,
  Position? position,
  String? error,
});
Future<MapPositionUpdate> fetchMapPosition({
  required LocationService location,
  required bool requestPermission,
  required LiveLocationController? liveLocation,
  required MapController mapController,
  required bool Function() shouldCenterCamera,
  required VoidCallback onCenteredCamera,
  required bool Function() isMounted,
}) async {
  try {
    LatLng? target;
    LocationAccess access;
    Position? position;
    if (liveLocation != null) {
      target = await liveLocation.acquireInitialPosition(
        requestPermission: requestPermission,
      );
      access =
          liveLocation.lastAccess ??
          (requestPermission
              ? await location.ensurePermission()
              : await location.checkAccess());
      if (access != LocationAccess.ready) {
        return (access: access, position: null, error: null);
      }
      if (target != null) {
        position = Position(
          latitude: target.latitude,
          longitude: target.longitude,
          timestamp: DateTime.now(),
          accuracy: liveLocation.accuracyM ?? 0,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        );
      }
    } else {
      access = requestPermission
          ? await location.ensurePermission()
          : await location.checkAccess();
      if (access != LocationAccess.ready) {
        return (access: access, position: null, error: null);
      }
      try {
        position = await location.currentPosition();
        target = LatLng(position.latitude, position.longitude);
      } on Exception catch (err) {
        recordHandledError('MapPos.gps', err);
        return (access: access, position: null, error: 'Posisi perangkat tidak tersedia. Coba lagi.');
      }
    }
    if (!isMounted()) return (access: access, position: position, error: null);
    if (target == null) {
      return (access: access, position: null, error: 'Posisi perangkat tidak tersedia. Coba lagi.');
    }
    final resolvedTarget = target;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!isMounted() || !shouldCenterCamera() || (liveLocation?.hasUserMovedMap ?? false)) return;
      onCenteredCamera();
      try { mapController.move(resolvedTarget, 15); } on StateError catch (err) { ignoreExpectedCleanup('MapPos.move', err); }
    });
    return (access: access, position: position, error: null);
  } on Exception catch (err) {
    recordHandledError('MapPos.access', err);
    return (
      access: LocationAccess.denied, position: null,
      error: requestPermission ? 'Izin lokasi tidak dapat diperiksa. Coba lagi.' : 'Status lokasi tidak tersedia. Coba lagi.',
    );
  }
}
