import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../location_service.dart';
import 'user_presence_pin.dart';

/// Mutable state container for LiveLocationController with monotonic anti-race sequence guards.
class LiveLocationState {
  LatLng? currentPoint;
  LatLng? lastSyncedPoint;
  double? accuracyM;
  double? speedMps;
  double? headingDeg;
  String locationSource = 'unconfirmed';
  String? locationName;
  String? activeIncidentId;
  String? lastSyncedIncidentId;
  LocationAccess? lastAccess;
  List<UserPresencePin> activeUsers = const [];
  DateTime? lastSyncedAt;
  Duration pollInterval = const Duration(seconds: 12);
  bool isSyncingPresence = false;
  bool isRefreshingUsers = false;
  bool hasUserMovedMap = false;
  bool disposed = false;
  int positionSeq = 0;
  int usersSeq = 0;

  bool applyGps(Position pos) {
    if (!pos.latitude.isFinite || !pos.longitude.isFinite) return false;
    currentPoint = LatLng(pos.latitude, pos.longitude);
    accuracyM = pos.accuracy.isFinite ? pos.accuracy : null;
    speedMps = (pos.speed.isFinite && pos.speed >= 0) ? pos.speed : null;
    headingDeg = (pos.heading.isFinite && pos.heading >= 0 && pos.heading <= 360) ? pos.heading : null;
    if (locationSource != 'gps') locationName = null;
    locationSource = 'gps';
    return true;
  }

  bool applyManual(LatLng point, {String? locationName}) {
    if (!point.latitude.isFinite || !point.longitude.isFinite) return false;
    ++positionSeq;
    currentPoint = point;
    accuracyM = null;
    locationSource = 'manual';
    hasUserMovedMap = true;
    if (locationName != null && locationName.trim().isNotEmpty) {
      this.locationName = locationName.trim();
    }
    return true;
  }

  void invalidateSequences() {
    ++positionSeq;
    ++usersSeq;
    isSyncingPresence = false;
    isRefreshingUsers = false;
  }
}
