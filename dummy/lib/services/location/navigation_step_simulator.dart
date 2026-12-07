import 'package:latlong2/latlong.dart';

/// Deterministic polyline step interpolator used by QA simulation and unit tests.
class NavigationStepSimulator {
  const NavigationStepSimulator._();

  static LatLng? interpolateStep(
    List<LatLng> points, {
    required int stepIndex,
    int totalSteps = 10,
  }) {
    if (points.isEmpty) return null;
    if (points.length == 1 || totalSteps <= 0) return points.last;
    final progress = (stepIndex / totalSteps).clamp(0.0, 1.0);
    if (progress >= 1.0) return points.last;

    final scaled = progress * (points.length - 1);
    final idx = scaled.floor();
    final t = scaled - idx;
    final a = points[idx];
    final b = points[(idx + 1).clamp(0, points.length - 1)];
    return LatLng(
      a.latitude + (b.latitude - a.latitude) * t,
      a.longitude + (b.longitude - a.longitude) * t,
    );
  }
}
