import 'package:latlong2/latlong.dart';

import 'responder_location_snapshot.dart';
export 'responder_location_snapshot.dart';

class RouteStep {
  final String name;
  final double distanceM;
  final double etaS;
  final String maneuverType;
  final String modifier;

  const RouteStep({
    required this.name,
    required this.distanceM,
    required this.etaS,
    required this.maneuverType,
    required this.modifier,
  });

  factory RouteStep.fromJson(Map<String, dynamic> json) => RouteStep(
        name: '${json['name'] ?? ''}',
        distanceM: (json['distance_m'] as num?)?.toDouble() ?? 0.0,
        etaS: (json['eta_s'] as num?)?.toDouble() ?? 0.0,
        maneuverType: '${json['maneuver_type'] ?? 'continue'}',
        modifier: '${json['modifier'] ?? ''}',
      );
}

class RouteOption {
  final int index;
  final double distanceM;
  final double etaS;
  final List<LatLng> points;
  final List<RouteStep> steps;

  const RouteOption({
    required this.index,
    required this.distanceM,
    required this.etaS,
    required this.points,
    required this.steps,
  });

  factory RouteOption.fromJson(Map<String, dynamic> json) {
    final pts = parseRouteLatLngList(json['points'] as List?);
    final rawSteps = (json['steps'] as List?) ?? const [];
    return RouteOption(
      index: (json['index'] as num?)?.toInt() ?? 0,
      distanceM: (json['distance_m'] as num?)?.toDouble() ?? 0.0,
      etaS: (json['eta_s'] as num?)?.toDouble() ?? 0.0,
      points: pts,
      steps: rawSteps.map((s) => RouteStep.fromJson(Map<String, dynamic>.from(s as Map))).toList(),
    );
  }
}

class RouteResult {
  final String source;
  final String profile;
  final bool estimateOnly;
  final bool arrived;
  final double trafficDelayS;
  final String? liveTrafficSource;
  final List<RouteOption> routes;

  const RouteResult({
    required this.source,
    this.profile = 'driving',
    required this.estimateOnly,
    required this.arrived,
    this.trafficDelayS = 0.0,
    this.liveTrafficSource,
    required this.routes,
  });

  RouteOption? selectedRoute(int index) {
    if (routes.isEmpty) return null;
    return (index >= 0 && index < routes.length) ? routes[index] : routes.first;
  }

  factory RouteResult.fromJson(Map<String, dynamic> json) {
    final rawRoutes = (json['routes'] as List?) ?? const [];
    final parsed = rawRoutes.map((r) => RouteOption.fromJson(Map<String, dynamic>.from(r as Map))).toList();
    if (parsed.isEmpty && json['distance_m'] != null) {
      parsed.add(RouteOption.fromJson(json));
    }
    return RouteResult(
      source: '${json['source'] ?? 'straight_line_stub'}',
      profile: '${json['profile'] ?? 'driving'}',
      estimateOnly: json['estimate_only'] == true,
      arrived: json['arrived'] == true,
      trafficDelayS: (json['traffic_delay_s'] as num?)?.toDouble() ?? 0.0,
      liveTrafficSource: json['live_traffic_source'] as String?,
      routes: parsed,
    );
  }
}
