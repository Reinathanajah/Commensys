import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../../widgets/map/animated_route_polyline.dart';
import 'participant_route_preview_helper.dart';

/// Drives staggered multi-participant snake fill-in animation on event focus.
class ParticipantRoutesAnimator {
  final AnimationController _ctrl;
  List<ParticipantMapOverlay> _overlays = const <ParticipantMapOverlay>[];

  ParticipantRoutesAnimator({required TickerProvider vsync})
      : _ctrl = AnimationController(vsync: vsync, duration: const Duration(milliseconds: 900));

  Listenable get listenable => _ctrl;

  List<({List<LatLng> points, Color color, bool isEstimateOnly})> visiblePolylines({required bool reducedMotion}) {
    if (_overlays.isEmpty) return const [];
    final val = reducedMotion ? 1.0 : _ctrl.value;
    if (val <= 0.0) return const [];
    final n = _overlays.length;
    final out = <({List<LatLng> points, Color color, bool isEstimateOnly})>[];
    for (var i = 0; i < n; i++) {
      final item = _overlays[i];
      if (item.routePoints.length < 2) continue;
      if (val >= 1.0) {
        out.add((points: item.routePoints, color: item.spectrumColor, isEstimateOnly: item.isEstimateOnly));
        continue;
      }
      final maxStagger = n > 1 ? 0.22 : 0.0;
      final offset = n > 1 ? (i / (n - 1)) * maxStagger : 0.0;
      final localT = ((val - offset) / math.max(0.1, 1.0 - maxStagger)).clamp(0.0, 1.0);
      final eased = Curves.easeInOutCubic.transform(localT);
      final sliced = sliceRoutePolylineByProgress(item.routePoints, eased);
      if (sliced.length >= 2) out.add((points: sliced, color: item.spectrumColor, isEstimateOnly: item.isEstimateOnly));
    }
    return out;
  }

  void animateOverlays(List<ParticipantMapOverlay> overlays, {required bool reducedMotion}) {
    _overlays = List<ParticipantMapOverlay>.unmodifiable(overlays);
    if (overlays.isEmpty) {
      _ctrl.value = 0.0;
      return;
    }
    if (reducedMotion) {
      _ctrl.value = 1.0;
      return;
    }
    _ctrl.forward(from: 0.0);
  }

  void updateOverlaysLive(List<ParticipantMapOverlay> overlays) {
    _overlays = List<ParticipantMapOverlay>.unmodifiable(overlays);
    if (overlays.isEmpty) {
      _ctrl.value = 0.0;
    } else if (!_ctrl.isAnimating && _ctrl.value <= 0.0) {
      _ctrl.value = 1.0;
    }
  }

  void clear() {
    _overlays = const <ParticipantMapOverlay>[];
    _ctrl.value = 0.0;
  }

  void dispose() => _ctrl.dispose();
}
