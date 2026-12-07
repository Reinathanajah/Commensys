import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../models/incident.dart';

const _geoDistance = Distance();

/// Returns true when [userId] created, accepted, or belongs to the accepted responders of [inc].
bool isUserRegisteredOnIncident(Incident inc, String? userId) {
  final uid = (userId ?? '').trim();
  if (uid.isEmpty) return false;
  if ((inc.reporterRef ?? '').trim() == uid) return true;
  if ((inc.acceptedBy ?? '').trim() == uid) return true;
  return inc.acceptedVolunteers.any((v) => v.trim() == uid);
}

/// Slices [points] monotonically by arc distance for [progress] in `[0.0, 1.0]`
/// so the polyline grows forward from origin and retracts smoothly in reverse.
List<LatLng> sliceRoutePolylineByProgress(List<LatLng> points, double progress) {
  if (points.length < 2 || !progress.isFinite || progress <= 0.0) {
    return const <LatLng>[];
  }
  if (progress >= 1.0) return points;

  final segLens = List<double>.filled(points.length - 1, 0.0);
  var totalLen = 0.0;
  for (var i = 0; i < points.length - 1; i++) {
    final len = math.max(0.0, _geoDistance.as(LengthUnit.Meter, points[i], points[i + 1]));
    segLens[i] = len;
    totalLen += len;
  }
  if (totalLen <= 0.0) return points;

  final targetDist = totalLen * progress.clamp(0.0, 1.0);
  final out = <LatLng>[points.first];
  var covered = 0.0;
  for (var i = 0; i < segLens.length; i++) {
    final segLen = segLens[i];
    final start = points[i];
    final end = points[i + 1];
    if (covered + segLen < targetDist) {
      out.add(end);
      covered += segLen;
      continue;
    }
    final frac = segLen <= 0.0 ? 1.0 : ((targetDist - covered) / segLen).clamp(0.0, 1.0);
    out.add(
      LatLng(
        start.latitude + (end.latitude - start.latitude) * frac,
        start.longitude + (end.longitude - start.longitude) * frac,
      ),
    );
    break;
  }
  return out.length >= 2 ? out : <LatLng>[points.first, out.last];
}

/// Coordinates Google-Maps-like forward snake fill-in and reverse untap retraction.
class MapRoutePreviewAnimator {
  final AnimationController _ctrl;
  List<LatLng> _targetPoints = const <LatLng>[];
  bool _retracting = false;

  MapRoutePreviewAnimator({required TickerProvider vsync})
      : _ctrl = AnimationController(
          vsync: vsync,
          duration: const Duration(milliseconds: 680),
          reverseDuration: const Duration(milliseconds: 520),
        );

  Listenable get listenable => _ctrl;
  bool get isRetracting => _retracting;

  List<LatLng> visiblePoints(List<LatLng> activePoints, {required bool isPreviewActive}) {
    if (!isPreviewActive) {
      if (!_retracting || _ctrl.value <= 0.0 || _targetPoints.length < 2) {
        return const <LatLng>[];
      }
      final t = Curves.easeInCubic.transform(_ctrl.value);
      return sliceRoutePolylineByProgress(_targetPoints, t);
    }
    final pts = activePoints.length >= 2 ? activePoints : _targetPoints;
    if (pts.length < 2) return const <LatLng>[];
    if (_ctrl.status == AnimationStatus.completed || _ctrl.value >= 1.0) return pts;
    final t = Curves.easeInOutCubic.transform(_ctrl.value);
    return sliceRoutePolylineByProgress(pts, t);
  }

  void showRoute(List<LatLng> points, {required bool reducedMotion, bool animateFromStart = true}) {
    if (points.length < 2) return;
    _retracting = false;
    _targetPoints = List<LatLng>.unmodifiable(points);
    if (reducedMotion) {
      _ctrl.value = 1.0;
      return;
    }
    if (animateFromStart) {
      _ctrl.forward(from: 0.0);
    } else if (!_ctrl.isAnimating && _ctrl.value < 1.0) {
      _ctrl.forward();
    }
  }

  void retractRoute(List<LatLng> previousPoints, {required bool reducedMotion, required VoidCallback onCleared}) {
    final pts = previousPoints.length >= 2 ? previousPoints : _targetPoints;
    if (reducedMotion || pts.length < 2 || _ctrl.value <= 0.0) {
      resetImmediate();
      onCleared();
      return;
    }
    _targetPoints = List<LatLng>.unmodifiable(pts);
    _retracting = true;
    _ctrl.reverse().then((_) {
      if (_retracting && _ctrl.value <= 0.0) {
        _retracting = false;
        _targetPoints = const <LatLng>[];
        onCleared();
      }
    });
  }

  void resetImmediate() {
    _retracting = false;
    _targetPoints = const <LatLng>[];
    _ctrl.value = 0.0;
  }

  void dispose() => _ctrl.dispose();
}
