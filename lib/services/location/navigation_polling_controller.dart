import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import '../api/api_http_exception.dart';
import '../api_client.dart';
import '../app_error_logger.dart';
import '../auth_session_service.dart';
import '../live_location_controller.dart';
import '../osrm/osrm_route_service.dart';
import 'navigation_presence_helper.dart';
import 'package:commensys_dummy/services/location/navigation_step_simulator.dart';
export 'package:commensys_dummy/services/location/navigation_step_simulator.dart';

const bool kAllowNavigationSimulation = !kReleaseMode;

class NavigationPollingController extends ChangeNotifier {
  final OsrmRouteService routeService;
  final LiveLocationController? liveLocation;
  final Duration movingInterval;
  final Duration stationaryInterval;
  final Duration presenceCooldown;
  final double arrivalThresholdM;
  final VoidCallback? onArrived;

  Timer? _timer;
  bool _disposed = false;
  bool _inFlight = false;
  DateTime? _lastPresenceUploadAt;
  LatLng? _lastMovedOrigin;
  int _simStep = 0;
  List<LatLng>? _frozenSimPoints;

  String? activeIncidentId;
  LatLng? destination;
  LatLng? origin;
  bool isNavigating = false;
  bool isMoving = false;
  bool isLoading = false;
  bool arrived = false;
  String? error;
  RouteResult? routeResult;
  int selectedRouteIndex = 0;

  NavigationPollingController({
    ApiClient? api, OsrmRouteService? routeService, AuthSessionService? authSession, this.liveLocation,
    this.movingInterval = const Duration(seconds: 4), this.stationaryInterval = const Duration(seconds: 10),
    this.presenceCooldown = const Duration(seconds: 3), this.arrivalThresholdM = 25.0, this.onArrived,
  }) : routeService = routeService ?? OsrmRouteService(api: api, authSession: authSession);

  RouteOption? get selectedRoute => routeResult?.selectedRoute(selectedRouteIndex);
  double? get distanceM => selectedRoute?.distanceM;
  double? get etaS => selectedRoute?.etaS;
  Duration get currentInterval => isMoving ? movingInterval : stationaryInterval;
  bool get isPolling => _timer != null && !_disposed;

  void start({required String incidentId, required LatLng destination, LatLng? initialOrigin, required bool accepted}) {
    stop();
    activeIncidentId = incidentId;
    this.destination = destination;
    isNavigating = accepted;
    arrived = false;
    routeResult = null;
    selectedRouteIndex = 0;
    _simStep = 0;
    _frozenSimPoints = null;
    origin = initialOrigin ?? liveLocation?.currentPoint;
    _lastMovedOrigin = origin;
    error = origin == null ? 'Menunggu lokasi GPS awal...' : null;
    liveLocation?.addListener(_onLiveLocationChanged);
    if (origin != null) unawaited(pollNow());
  }

  void _onLiveLocationChanged() {
    final pt = liveLocation?.currentPoint;
    if (pt == null || _disposed) return;
    final hadOrigin = origin != null;
    updateOrigin(pt);
    if (!hadOrigin && activeIncidentId != null && !arrived) unawaited(pollNow());
  }

  void updateOrigin(LatLng nextOrigin) {
    if (_lastMovedOrigin != null) isMoving = routeService.distanceMeters(_lastMovedOrigin!, nextOrigin) >= 8.0;
    _lastMovedOrigin = nextOrigin;
    origin = nextOrigin;
    if (error == 'Menunggu lokasi GPS awal...') error = null;
    if (!_disposed) notifyListeners();
  }

  void selectAlternativeRoute(int index) {
    selectedRouteIndex = index;
    _frozenSimPoints = null;
    if (!_disposed) notifyListeners();
  }

  Future<void> pollNow({String locationSource = 'gps'}) async {
    if (_disposed || _inFlight || arrived || activeIncidentId == null || origin == null) return;
    _inFlight = true;
    isLoading = routeResult == null;
    if (!_disposed) notifyListeners();
    try {
      if (isNavigating) {
        _lastPresenceUploadAt = await uploadNavigationPresenceIfDue(routeService: routeService, origin: origin!, incidentId: activeIncidentId, locationSource: locationSource, lastUploadedAt: _lastPresenceUploadAt, cooldown: presenceCooldown);
      }
      final result = isNavigating
          ? await routeService.fetchEtaRoute(incidentId: activeIncidentId!, origin: origin!)
          : await routeService.fetchRoutePreview(incidentId: activeIncidentId!, origin: origin!);
      if (_disposed) return;
      routeResult = result;
      error = null;
      final dist = selectedRoute?.distanceM ?? routeService.distanceMeters(origin!, destination!);
      if (isNavigating && (result.arrived || dist <= arrivalThresholdM)) {
        arrived = true; stop(); onArrived?.call(); return;
      }
      _scheduleNext();
    } on ApiHttpException catch (e) { _onPollErr(e); } on Exception catch (e) { _onPollErr(e); }
    finally { _inFlight = false; isLoading = false; if (!_disposed) notifyListeners(); }
  }

  void _onPollErr(Object e) { recordHandledError('NavPoll', e); error = extractReadableApiError(e, fallback: '$e'); _scheduleNext(); }

  Future<void> advanceSimulationStep({int totalSteps = 5}) async {
    if (!kAllowNavigationSimulation) throw UnsupportedError('Navigation simulation is disabled in release builds.');
    if (_disposed || _inFlight || arrived || !isNavigating) return;
    _frozenSimPoints ??= List<LatLng>.from(
      selectedRoute?.points ?? (origin != null && destination != null ? [origin!, destination!] : const <LatLng>[]),
    );
    if (_frozenSimPoints!.isEmpty) return;
    _simStep += 1;
    final next = NavigationStepSimulator.interpolateStep(_frozenSimPoints!, stepIndex: _simStep, totalSteps: totalSteps);
    if (next == null) return;
    updateOrigin(next);
    _lastPresenceUploadAt = null;
    await pollNow(locationSource: 'simulated');
  }

  void _scheduleNext() {
    _timer?.cancel();
    if (!_disposed && !arrived && activeIncidentId != null) _timer = Timer(currentInterval, () => unawaited(pollNow()));
  }

  void stop() { _timer?.cancel(); _timer = null; _frozenSimPoints = null; }

  @override
  void dispose() { _disposed = true; stop(); liveLocation?.removeListener(_onLiveLocationChanged); super.dispose(); }
}
