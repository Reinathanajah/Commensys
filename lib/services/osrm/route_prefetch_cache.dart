import 'package:latlong2/latlong.dart';

import '../../models/incident.dart';
import '../api/api_http_exception.dart';
import '../api_client.dart';
import '../app_error_logger.dart';
import 'route_models.dart';

class _CachedRouteEntry {
  final RouteResult route;
  final DateTime fetchedAt;
  const _CachedRouteEntry(this.route, this.fetchedAt);
}

/// Parallel 3-mode OSRM/TomTom route prefetch cache for synchronous 0 ms travel-mode switching.
class RoutePrefetchCache {
  static const List<String> allModes = <String>['foot', 'motorcycle', 'driving'];
  static const Duration defaultTtl = Duration(seconds: 90);
  static const int maxEntries = 128;

  final Duration ttl;
  final Map<String, _CachedRouteEntry> _entries = <String, _CachedRouteEntry>{};
  final Map<String, Future<RouteResult?>> _inFlight = <String, Future<RouteResult?>>{};

  RoutePrefetchCache({this.ttl = defaultTtl});

  static String normalizeMode(String? raw) {
    final clean = (raw ?? 'foot').trim().toLowerCase();
    if (clean == 'driving' || clean == 'car' || clean == 'mobil' || clean == 'auto') return 'driving';
    if (clean == 'motorcycle' || clean == 'motor' || clean == 'two_wheeler') return 'motorcycle';
    return 'foot';
  }

  String _key(String incidentId, LatLng origin, String mode) =>
      '$incidentId::${origin.latitude.toStringAsFixed(4)},${origin.longitude.toStringAsFixed(4)}::${normalizeMode(mode)}';

  RouteResult? getCached(String incidentId, LatLng origin, String mode, {DateTime? now}) {
    final k = _key(incidentId, origin, mode);
    final entry = _entries[k];
    if (entry == null) return null;
    final refNow = now ?? DateTime.now();
    if (refNow.difference(entry.fetchedAt) >= ttl) {
      _entries.remove(k);
      return null;
    }
    return entry.route;
  }

  static bool isCacheableRoadRoute(RouteResult route) =>
      !route.estimateOnly &&
      route.routes.isNotEmpty &&
      route.routes.first.points.length >= 2;

  void put(String incidentId, LatLng origin, String mode, RouteResult route, {DateTime? now}) {
    if (!isCacheableRoadRoute(route)) return;
    final k = _key(incidentId, origin, mode);
    _entries.remove(k);
    _entries[k] = _CachedRouteEntry(route, now ?? DateTime.now());
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  Future<RouteResult?> fetchSingleMode({
    required ApiClient api,
    String? authHeader,
    required LatLng origin,
    required Incident incident,
    required String mode,
  }) {
    final norm = normalizeMode(mode);
    final hit = getCached(incident.id, origin, norm);
    if (hit != null) return Future<RouteResult?>.value(hit);
    final k = _key(incident.id, origin, norm);
    final active = _inFlight[k];
    if (active != null) return active;

    final task = () async {
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final raw = await api.fetchRoutes(
            fromLat: origin.latitude,
            fromLng: origin.longitude,
            toLat: incident.latitude,
            toLng: incident.longitude,
            incidentId: incident.id,
            profile: norm,
            authorizationHeader: authHeader,
          );
          final parsed = RouteResult.fromJson(raw);
          if (isCacheableRoadRoute(parsed)) {
            put(incident.id, origin, norm, parsed);
            return parsed;
          }
          if (attempt == 1 && parsed.routes.isNotEmpty && parsed.routes.first.points.length >= 2) {
            return parsed;
          }
        } on ApiHttpException catch (err) {
          recordHandledError('RoutePrefetchCache', err);
        } on Exception catch (err) {
          recordHandledError('RoutePrefetchCache', err);
        }
        if (attempt == 0) await Future<void>.delayed(const Duration(milliseconds: 80));
      }
      return null;
    }();
    _inFlight[k] = task;
    return task.whenComplete(() {
      if (identical(_inFlight[k], task)) _inFlight.remove(k);
    });
  }

  Future<Map<String, RouteResult>> prefetchAllModes({
    required ApiClient api,
    String? authHeader,
    required LatLng origin,
    required Incident incident,
  }) async {
    final out = <String, RouteResult>{};
    await Future.wait(allModes.map((m) async {
      final res = await fetchSingleMode(
        api: api, authHeader: authHeader, origin: origin, incident: incident, mode: m,
      );
      if (res != null) out[m] = res;
    }));
    return out;
  }

  void clear() {
    _entries.clear();
    _inFlight.clear();
  }
}
