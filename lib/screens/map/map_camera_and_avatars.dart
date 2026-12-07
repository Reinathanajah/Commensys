import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../../models/incident.dart';
import '../../services/api/api_http_exception.dart';
import '../../services/api_client.dart';
import '../../services/app_error_logger.dart';
import '../../services/live_location_controller.dart';
import '../../widgets/map/osm_avatar_pin.dart';
import '../../widgets/map/osm_map.dart';

/// Computes an optimal zoom level (`4.5..17.5`) so any local or cross-city route fits comfortably.
double computeOptimalRouteZoom(LatLngBounds bounds) {
  final latSpan = (bounds.north - bounds.south).abs();
  final lngSpan = (bounds.east - bounds.west).abs();
  final maxDegSpan = math.max(latSpan * 1.25, lngSpan).clamp(0.0005, 18.0);
  final rawZoom = math.log(360.0 / (maxDegSpan * 2.15)) / math.ln2;
  return rawZoom.clamp(4.5, 17.5);
}

void _guardCam(String area, VoidCallback fn) {
  try { fn(); } on StateError catch (err) { ignoreExpectedCleanup(area, err); } on AssertionError catch (err) { ignoreExpectedCleanup(area, err); }
}

/// Smoothly centers on [target] without overriding route bounds unless requested.
void focusMapCameraOnPoint(MapController controller, LatLng target, {double? zoom}) =>
    _guardCam('MapCamera.focus', () => controller.move(target, zoom ?? controller.camera.zoom.clamp(12.5, 16.5)));

/// Automatically adjusts map camera zoom & centers on route bounds with comfortable margins.
void fitMapCameraToRoute({
  required MapController controller, required List<LatLng> routePoints,
  LatLng? origin, LatLng? destination, List<LatLng> extraPoints = const <LatLng>[],
}) {
  final allPts = <LatLng>[if (origin != null) origin, ...routePoints, if (destination != null) destination, ...extraPoints];
  if (allPts.isEmpty) return;
  if (allPts.length == 1) { focusMapCameraOnPoint(controller, allPts.first, zoom: 15.5); return; }
  final bounds = LatLngBounds.fromPoints(allPts), optimalZoom = computeOptimalRouteZoom(bounds);
  final hasDistinctSpan = (bounds.north - bounds.south).abs() > 1e-5 || (bounds.east - bounds.west).abs() > 1e-5;
  if (!hasDistinctSpan) { focusMapCameraOnPoint(controller, bounds.center, zoom: 16.5); return; }
  _guardCam('MapCamera.fit', () {
    final fitted = controller.fitCamera(CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(32), maxZoom: 17.5, minZoom: 4.5));
    if (!fitted) controller.move(bounds.center, optimalZoom);
  });
}

/// Smoothly animates the map camera back to [target] at zoom 15, obeying reduced motion.
Future<void> animateMapCameraTo({
  required TickerProvider vsync, required MapController controller, required LatLng target,
  required bool reducedMotion, required bool Function() isMounted, double targetZoom = 15.0,
}) async {
  LatLng? startCenter;
  double startZoom = targetZoom;
  try { startCenter = controller.camera.center; startZoom = controller.camera.zoom; } on StateError {
    _guardCam('MapCamera.animInit', () => controller.move(target, targetZoom)); return;
  } on AssertionError { _guardCam('MapCamera.animInit', () => controller.move(target, targetZoom)); return; }
  if (reducedMotion) { _guardCam('MapCamera.reduced', () => controller.move(target, targetZoom)); return; }
  final ac = AnimationController(vsync: vsync, duration: const Duration(milliseconds: 300));
  final curve = CurvedAnimation(parent: ac, curve: Curves.easeOutCubic);
  void tick() {
    if (!isMounted()) return;
    final t = curve.value;
    _guardCam('MapCamera.tick', () => controller.move(LatLng(startCenter!.latitude + (target.latitude - startCenter.latitude) * t, startCenter.longitude + (target.longitude - startCenter.longitude) * t), startZoom + (targetZoom - startZoom) * t));
  }
  ac.addListener(tick);
  try { await ac.forward(); } on TickerCanceled catch (err) { ignoreExpectedCleanup('MapCamera.anim', err); } finally { ac.removeListener(tick); ac.dispose(); }
}

Future<Map<String, MapAvatarInfo>> loadMapDirectoryAvatars({required ApiClient? api, required String authHeader}) async {
  final auth = authHeader.trim();
  if (api == null || auth.isEmpty) return const {};
  try {
    final rows = await api.fetchUsersDirectory(authorizationHeader: auth);
    final out = <String, MapAvatarInfo>{};
    for (final row in rows) {
      final id = '${row['id'] ?? ''}'.trim(), uname = '${row['username'] ?? ''}'.trim().toLowerCase();
      final rawAvatar = row['avatar_data']?.toString().trim(), rawColor = row['avatar_color']?.toString().trim();
      final info = (
        avatarData: (rawAvatar != null && rawAvatar.isNotEmpty) ? rawAvatar : null,
        avatarColor: (rawColor != null && rawColor.isNotEmpty) ? rawColor : null,
        identityKey: id.isNotEmpty ? id : (uname.isNotEmpty ? uname : 'user'),
      );
      if (id.isNotEmpty) out[id] = info;
      if (uname.isNotEmpty) out[uname] = info;
    }
    return out;
  } on ApiHttpException catch (err) {
    recordHandledError('MapAvatars', err);
    return const {};
  } on Exception catch (err) {
    recordHandledError('MapAvatars', err);
    return const {};
  }
}

Future<List<Incident>?> fetchMapIncidentList({required ApiClient? api, required String authHeader}) async {
  if (api == null) return null;
  try {
    final rows = await api.fetchIncidents(authorizationHeader: authHeader);
    return rows.map(Incident.fromMap).toList();
  } on ApiHttpException catch (err) {
    recordHandledError('MapIncidents', err);
    return null;
  } on Exception catch (err) {
    recordHandledError('MapIncidents', err);
    return null;
  }
}

bool recenterMapToUserOrigin({
  required BuildContext context, required TickerProvider vsync, required MapController controller,
  required LiveLocationController? liveLocation, required Position? position, required bool Function() isMounted,
}) {
  liveLocation?.recenterCameraFollow();
  final origin = liveLocation?.currentPoint ?? (position != null ? LatLng(position.latitude, position.longitude) : null);
  animateMapCameraTo(
    vsync: vsync, controller: controller, target: origin ?? initialMapCenter,
    reducedMotion: MediaQuery.maybeOf(context)?.disableAnimations ?? false, isMounted: isMounted,
  );
  return origin == null;
}
