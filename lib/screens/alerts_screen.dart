import 'dart:async';

import 'package:flutter/material.dart';

import '../models/incident.dart';
import '../services/api/api_http_exception.dart';
import '../services/api_client.dart';
import '../services/app_config.dart';
import '../services/app_error_logger.dart';
import '../services/auth_session_service.dart';
import '../services/audio/incident_audio_player_service.dart';
import '../services/coherence/in_app_event_banner_helper.dart';
import '../services/location/responder_tracker_controller.dart';
import '../services/offline/offline_submission_queue.dart';
import '../services/relations/user_relations_controller.dart';
import '../services/reporter_coherence_controller.dart';
import '../services/websocket_service.dart';
import '../theme/app_tokens.dart';
import 'alerts/alerts_body.dart';
import 'alerts/alerts_data_helper.dart';
import 'alerts/alerts_realtime_helper.dart';
import 'alerts/alerts_spotlight_helper.dart';

class AlertsScreen extends StatefulWidget {
  final ApiClient api; final CoordinationSocket socket; final ReporterCoherenceController? coherence;
  final AuthSessionService? authSession; final IncidentAudioPlayerService? audioPlayer;
  final OfflineSubmissionQueue? offlineQueue; final ResponderTrackerController? responderTracker;
  final UserRelationsController? relations; final VoidCallback? onOpenMap;
  final ValueNotifier<ResolvedTicketSpotlightRequest?>? spotlightRequest;
  const AlertsScreen({
    super.key, required this.api, required this.socket, this.coherence, this.authSession,
    this.audioPlayer, this.offlineQueue, this.responderTracker, this.relations, this.onOpenMap, this.spotlightRequest,
  });

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  final List<Incident> _serverIncidents = [];
  final GlobalKey _resolvedPillKey = GlobalKey();
  StreamSubscription<Map<String, dynamic>>? _wsSub;
  String _filter = 'all';
  bool _loading = true, _pressingResolved = false;
  int _refreshSeq = 0, _spotlightSeq = 0, _lastMutedCount = 0;

  @override
  void initState() {
    super.initState();
    _lastMutedCount = widget.relations?.mutedUsers.length ?? 0;
    toggleAlertsListeners(widget.coherence, widget.offlineQueue, widget.relations, _onModelChanged, true);
    AppConfig.baseUrlListenable.addListener(_refresh);
    widget.spotlightRequest?.addListener(_onSpotlightRequested);
    _wsSub = widget.socket.messages.listen((frame) {
      if (!mounted) return;
      if (applyWsFrameToAlertList(serverIncidents: _serverIncidents, frame: frame, coherence: widget.coherence)) { _refresh(); } else { setState(() {}); }
    });
    widget.coherence?.hydrateInitialIncidents();
    _refresh();
  }

  @override
  void didUpdateWidget(covariant AlertsScreen old) {
    super.didUpdateWidget(old);
    if (old.spotlightRequest != widget.spotlightRequest) {
      old.spotlightRequest?.removeListener(_onSpotlightRequested);
      widget.spotlightRequest?.addListener(_onSpotlightRequested);
    }
    if (old.coherence != widget.coherence || old.offlineQueue != widget.offlineQueue || old.relations != widget.relations) {
      toggleAlertsListeners(old.coherence, old.offlineQueue, old.relations, _onModelChanged, false);
      toggleAlertsListeners(widget.coherence, widget.offlineQueue, widget.relations, _onModelChanged, true);
    }
  }

  void _onModelChanged() {
    if (!mounted) return;
    final nextMutedCount = widget.relations?.mutedUsers.length ?? _lastMutedCount;
    final didUnhide = nextMutedCount < _lastMutedCount;
    _lastMutedCount = nextMutedCount;
    setState(() {});
    if (didUnhide) unawaited(_refresh());
  }

  void _onSpotlightRequested() {
    final req = widget.spotlightRequest?.value;
    if (!mounted || req == null) return;
    final seq = ++_spotlightSeq;
    unawaited(runAlertsResolvedSpotlight(
      request: req, requestSeq: seq, currentSeq: () => _spotlightSeq, isMounted: () => mounted,
      reducedMotion: () => MediaQuery.maybeDisableAnimationsOf(context) ?? false,
      resolvedPillKey: _resolvedPillKey, serverIncidents: _serverIncidents, coherence: widget.coherence,
      setPressingResolved: (v) { if (mounted) setState(() => _pressingResolved = v); },
      commitResolvedSnapshot: (snap) => setState(() => upsertAlertListSnapshot(_serverIncidents, snap)),
      selectFilter: _selectFilter, resolveFilteredItems: () => _filtered('resolved'), openTicketDialog: _openTicketDialog,
    ));
  }

  Future<void> _flushOfflineQueue() async {
    await widget.offlineQueue?.flush(authorizationHeader: widget.authSession?.currentSession?.authorizationHeader, onSynced: widget.coherence?.recordLocalIncident);
    await _refresh();
  }

  Future<void> _refresh() async {
    final seq = ++_refreshSeq;
    setState(() => _loading = true);
    try {
      final fetched = await loadMergedAlerts(api: widget.api, authSession: widget.authSession, filter: _filter);
      if (mounted && seq == _refreshSeq) {
        if (_filter == 'all') widget.coherence?.adoptServerIncidents(fetched, pruneMissing: true);
        setState(() => _serverIncidents..clear()..addAll(fetched));
      }
    } on ApiHttpException catch (err) { recordHandledError('AlertsRefresh', err); } on Exception catch (err) { recordHandledError('AlertsRefresh', err); }
    finally { if (mounted && seq == _refreshSeq) setState(() => _loading = false); }
  }

  Future<void> _performAction(Future<Map<String, dynamic>> Function(String auth) call, {Incident? target, String? action}) => executeAlertScreenAction(
    context: context, isMounted: () => mounted, authSession: widget.authSession, call: call, serverIncidents: _serverIncidents,
    coherence: widget.coherence, setStateFn: setState, refreshFn: _refresh, onResolveSelected: () => _filter = 'resolved', target: target, action: action,
  );

  @override
  void dispose() {
    AppConfig.baseUrlListenable.removeListener(_refresh);
    _spotlightSeq++; widget.spotlightRequest?.removeListener(_onSpotlightRequested);
    toggleAlertsListeners(widget.coherence, widget.offlineQueue, widget.relations, _onModelChanged, false); _wsSub?.cancel(); super.dispose();
  }

  void _selectFilter(String next) {
    final switched = next == 'tasks' || _filter == 'tasks' || next == 'recommended' || _filter == 'recommended';
    setState(() => _filter = next);
    if (switched) _refresh();
  }

  List<Incident> _filtered(String f) => filterAlertsWithRelations(
    serverIncidents: _serverIncidents, coherence: widget.coherence, relations: widget.relations, filter: f, currentUserId: widget.authSession?.currentSession?.userId,
  );

  Future<void> _openTicketDialog(Incident inc, List<Incident> all) => openAlertsTicketDetailDialog(
    context, incident: inc, api: widget.api, authSession: widget.authSession, relations: widget.relations, allIncidents: all, audioPlayer: widget.audioPlayer,
    onOpenMap: widget.onOpenMap, onDecision: (a) => _performAction((auth) => executeAlertTicketDecision(api: widget.api, incident: inc, action: a, authHeader: auth, coherence: widget.coherence), target: inc, action: a),
  );

  @override
  Widget build(BuildContext context) {
    final session = widget.authSession?.currentSession, all = _filtered('all'), items = _filtered(_filter);
    return Scaffold(
      backgroundColor: AppTokens.navyCanvasTop,
      appBar: AppBar(backgroundColor: AppTokens.navyCanvasTop, foregroundColor: Colors.white, elevation: 0, title: const Text('Laporan & Peringatan', style: TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800))),
      body: AlertsScreenBody(
        api: widget.api, offlineQueue: widget.offlineQueue, audioPlayer: widget.audioPlayer, filter: _filter, pressingResolved: _pressingResolved, resolvedPillKey: _resolvedPillKey,
        role: session?.role, currentUserId: session?.userId, authHeader: session?.authorizationHeader, loading: _loading, items: items, allIncidents: all,
        onRefresh: _refresh, onFlushQueue: _flushOfflineQueue, onPerformAction: _performAction,
        onSelectFilter: (n) { _spotlightSeq++; _pressingResolved = false; _selectFilter(n); },
        onTapIncident: (inc) => _openTicketDialog(inc, all),
      ),
    );
  }
}
