import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import '../models/incident.dart';
import '../services/api_client.dart';
import '../services/app_config.dart';
import '../services/audio/incident_audio_player_service.dart';
import '../services/auth_session_service.dart';
import '../services/live_location_controller.dart';
import '../services/location/responder_tracker_controller.dart';
import '../services/location_service.dart';
import '../services/relations/user_relations_controller.dart';
import '../services/reporter_coherence_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/map/osm_avatar_pin.dart';
import '../widgets/map/osm_map.dart';
import '../widgets/map/resolved_location_helper.dart';
import '../widgets/sos/home/incident_media_prefetch.dart';
import 'map/filter/map_location_filter_controller.dart';
import 'map/filter/map_location_filter_overlay.dart';
import 'map/map_camera_and_avatars.dart';
import 'map/map_location_helper.dart';
import 'map/map_navigation_helper.dart';
import 'map/map_screen_body.dart';
class MapScreen extends StatefulWidget {
  final LocationService location;
  final LiveLocationController? liveLocation;
  final ReporterCoherenceController? coherence;
  final ResponderTrackerController? responderTracker;
  final ApiClient? api;
  final AuthSessionService? authSession;
  final IncidentAudioPlayerService? audioPlayer;
  final UserRelationsController? relations;
  const MapScreen({super.key, required this.location, this.liveLocation, this.coherence, this.responderTracker, this.api, this.authSession, this.audioPlayer, this.relations});
  @override
  State<MapScreen> createState() => _MapScreenState();
}
class _MapScreenState extends State<MapScreen> with WidgetsBindingObserver, TickerProviderStateMixin {
  final _mapController = MapController();
  late final MapLocationFilterController _locationFilter = MapLocationFilterController(
    api: widget.api ?? widget.coherence?.api,
    authSession: widget.authSession,
    liveLocation: widget.liveLocation,
    fallbackPointProvider: () => _position != null ? LatLng(_position!.latitude, _position!.longitude) : null,
    onFocusRequested: _focusCameraOnFilter,
  );
  bool _showFilterOverlay = false;
  final List<Incident> _fallbackIncidents = <Incident>[];
  final Set<String> _seenCoherenceIds = <String>{};
  Map<String, MapAvatarInfo> _directoryAvatars = const {};
  LocationAccess? _access;
  Position? _position;
  String? _error;
  String _currentLocationAddress = '';
  bool _loading = true, _refreshing = false, _tileFailed = false, _hasCenteredInitialCamera = false;
  double _refreshTurns = 0.0;
  int _refreshEpoch = 0, _addressPollSeq = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.coherence?.addListener(_onUpstreamChanged);
    syncRemovedCoherenceIds(_seenCoherenceIds, widget.coherence?.recentIncidents);
    widget.authSession?.sessionListenable.addListener(_onSessionChanged);
    AppConfig.baseUrlListenable.addListener(_onSessionChanged);
    final initPt = widget.liveLocation?.currentPoint ?? initialMapCenter;
    _currentLocationAddress = normalizeDisplayLocationName(widget.liveLocation?.locationName, initPt.latitude, initPt.longitude);
    _loadLocation(requestPermission: false, pollAddress: true); _loadMapIncidents(); _loadDirectoryAvatars();
  }
  @override
  void didUpdateWidget(covariant MapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coherence != widget.coherence) {
      oldWidget.coherence?.removeListener(_onUpstreamChanged);
      widget.coherence?.addListener(_onUpstreamChanged);
      syncRemovedCoherenceIds(_seenCoherenceIds, widget.coherence?.recentIncidents);
    }
    if (oldWidget.authSession != widget.authSession) { oldWidget.authSession?.sessionListenable.removeListener(_onSessionChanged); widget.authSession?.sessionListenable.addListener(_onSessionChanged); }
  }
  void _onUpstreamChanged() {
    if (!mounted) return;
    final purged = syncRemovedCoherenceIds(_seenCoherenceIds, widget.coherence?.recentIncidents);
    setState(() { if (purged.isNotEmpty) _fallbackIncidents.removeWhere((item) => purged.contains(item.id)); });
  }
  void _onSessionChanged() { if (mounted) { setState(() {}); _loadMapIncidents(); _loadDirectoryAvatars(); } }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadLocation(requestPermission: false, preservePosition: true);
  }
  Future<void> _pollCurrentOfficialAddress({LatLng? fallbackPoint}) async {
    final pt = widget.liveLocation?.currentPoint ?? (_position != null ? LatLng(_position!.latitude, _position!.longitude) : (fallbackPoint ?? initialMapCenter));
    if (mounted) setState(() => _currentLocationAddress = normalizeDisplayLocationName(widget.liveLocation?.locationName, pt.latitude, pt.longitude));
    if (widget.api == null) return;
    final seq = ++_addressPollSeq;
    final place = await resolveCoordinatesToPlace(widget.api, pt, authorizationHeader: widget.authSession?.currentSession?.authorizationHeader);
    if (mounted && seq == _addressPollSeq) setState(() => _currentLocationAddress = normalizeDisplayLocationName(place.formatted, pt.latitude, pt.longitude));
  }
  Future<void> _loadMapIncidents() async {
    if (widget.coherence != null) {
      await widget.coherence!.refreshActiveIncidents(forceFull: true);
      if (mounted && widget.coherence!.recentIncidents.isNotEmpty) return;
    }
    final rows = await fetchMapIncidentList(api: widget.api ?? widget.coherence?.api, authHeader: widget.authSession?.currentSession?.authorizationHeader ?? '');
    if (mounted && rows != null) { if (rows.isNotEmpty) { widget.coherence?.adoptServerIncidents(rows); } setState(() => _fallbackIncidents..clear()..addAll(rows)); }
  }
  Future<void> _loadDirectoryAvatars() async {
    final avatars = await loadMapDirectoryAvatars(api: widget.api ?? widget.authSession?.api, authHeader: widget.authSession?.currentSession?.authorizationHeader ?? '');
    if (mounted && avatars.isNotEmpty) setState(() => _directoryAvatars = avatars);
  }
  Future<void> _loadLocation({required bool requestPermission, bool preservePosition = false, bool pollAddress = false}) async {
    setState(() { _loading = !preservePosition; if (!requestPermission && !preservePosition) _position = null; _error = null; });
    final res = await fetchMapPosition(
      location: widget.location, requestPermission: requestPermission, liveLocation: widget.liveLocation, mapController: _mapController,
      shouldCenterCamera: () => !_hasCenteredInitialCamera, onCenteredCamera: () => _hasCenteredInitialCamera = true, isMounted: () => mounted,
    );
    if (!mounted) return;
    setState(() { _loading = false; _access = res.access; if (res.position != null) _position = res.position; _error = res.error; });
    if (pollAddress) await _pollCurrentOfficialAddress(fallbackPoint: res.position != null ? LatLng(res.position!.latitude, res.position!.longitude) : null);
  }
  void _focusCameraOnFilter(LatLng center, double zoom, List<double>? bbox) {
    if (!mounted) return;
    _hasCenteredInitialCamera = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        if (bbox != null && bbox.length == 4) {
          _mapController.fitCamera(
            CameraFit.bounds(
              bounds: LatLngBounds(LatLng(bbox[0], bbox[1]), LatLng(bbox[2], bbox[3])),
              padding: const EdgeInsets.all(28),
            ),
          );
        } else {
          _mapController.move(center, zoom);
        }
      } on StateError {
        // Main map camera attaches after first frame.
      }
    });
  }

  void _recenterToOrigin() {
    _hasCenteredInitialCamera = true;
    if (recenterMapToUserOrigin(context: context, vsync: this, controller: _mapController, liveLocation: widget.liveLocation, position: _position, isMounted: () => mounted)) {
      _loadLocation(requestPermission: true, preservePosition: true);
    }
  }
  Future<void> _refreshRealtime() async {
    setState(() { _refreshing = true; _refreshTurns += 1.0; _refreshEpoch += 1; });
    try {
      await Future.wait([if (widget.liveLocation != null) widget.liveLocation!.refreshActiveUsers(), if (widget.liveLocation != null) widget.liveLocation!.syncPresenceNow(force: true), _loadMapIncidents(), _loadDirectoryAvatars(), _loadLocation(requestPermission: false, preservePosition: true, pollAddress: true)]);
    } finally { if (mounted) setState(() => _refreshing = false); }
  }
  Future<void> _openSettings() async {
    final opened = _access == LocationAccess.serviceDisabled ? await widget.location.openLocationSettings() : await widget.location.openAppSettings();
    if (!opened && mounted) setState(() => _error = 'Settings tidak dapat dibuka pada perangkat ini.');
  }
  @override
  void dispose() { WidgetsBinding.instance.removeObserver(this); AppConfig.baseUrlListenable.removeListener(_onSessionChanged); widget.coherence?.removeListener(_onUpstreamChanged); widget.authSession?.sessionListenable.removeListener(_onSessionChanged); _locationFilter.dispose(); _mapController.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final incList = widget.coherence?.recentIncidents.isNotEmpty == true ? widget.coherence!.recentIncidents : _fallbackIncidents;
    warmIncidentMediaBatch(context, incList, authorizationHeader: widget.authSession?.currentSession?.authorizationHeader, audioPlayer: widget.audioPlayer);
    final fallbackCenter = widget.liveLocation?.currentPoint ?? (_position != null ? LatLng(_position!.latitude, _position!.longitude) : initialMapCenter);
    return Scaffold(
      backgroundColor: AppTokens.navyCanvasTop,
      appBar: buildMapTopBar(onRecenterPin: _recenterToOrigin, onRefresh: _refreshing ? null : _refreshRealtime, refreshTurns: _refreshTurns, reducedMotion: MediaQuery.maybeOf(context)?.disableAnimations ?? false),
      body: Stack(
        children: [
          MapScreenBody(
            access: _access, position: _position, error: _error, loading: _loading || _refreshing,
            tileFailed: _tileFailed, mapController: _mapController, liveLocation: widget.liveLocation,
            coherence: widget.coherence, responderTracker: widget.responderTracker, api: widget.api, authSession: widget.authSession, relations: widget.relations,
            fallbackIncidents: _fallbackIncidents, directoryAvatars: _directoryAvatars, currentLocationAddress: _currentLocationAddress, refreshEpoch: _refreshEpoch,
            locationFilter: _locationFilter,
            onOpenLocationFilter: () => setState(() => _showFilterOverlay = true),
            onOpenIncidentDetail: (inc) => openMapTicketDetailModal(context: context, incident: inc, api: widget.api, authSession: widget.authSession, audioPlayer: widget.audioPlayer, responderTracker: widget.responderTracker, relations: widget.relations, coherence: widget.coherence, allIncidents: incList, directoryAvatars: _directoryAvatars, onRefreshIncidents: _loadMapIncidents),
            onOpenSettings: _openSettings, onActivateLocation: () => _loadLocation(requestPermission: true, pollAddress: true),
            onTileError: () { if (mounted && !_tileFailed) setState(() => _tileFailed = true); },
          ),
          if (_showFilterOverlay)
            Positioned.fill(
              child: MapLocationFilterOverlay(
                controller: _locationFilter,
                sourceIncidents: incList,
                fallbackCenter: fallbackCenter,
                selfAvatar: resolveSelfMapAvatar(widget.authSession),
                directoryAvatars: _directoryAvatars,
                onClose: () => setState(() => _showFilterOverlay = false),
                onCleared: _recenterToOrigin,
              ),
            ),
        ],
      ),
    );
  }
}
