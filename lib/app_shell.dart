import 'package:flutter/material.dart';

import 'services/api_client.dart';
import 'services/auth_session_service.dart';
import 'services/audio/incident_audio_player_service.dart';
import 'services/live_location_controller.dart';
import 'services/location_service.dart';
import 'services/offline/offline_submission_queue.dart';
import 'services/websocket_service.dart';
import 'screens/sos/sos_controller_helpers.dart';
import 'services/coherence/event_notification_dispatcher.dart';
import 'services/notifications/home_widget_platform_bridge.dart';
import 'shell/app_shell_reporter_view.dart';
import 'shell/app_shell_services.dart';
import 'package:commensys_dummy/shell/phone_dummy_route_host.dart';
import 'widgets/survey/in_app_survey_dialog.dart';

class AppShell extends StatefulWidget {
  final int initialTab;
  final ApiClient? api;
  final CoordinationSocket? socket;
  final AuthSessionService? authSession;
  final LocationService? location;
  final LiveLocationController? liveLocation;
  final IncidentAudioPlayerService? audioPlayer;
  final OfflineSubmissionQueue? offlineQueue;
  final VoidCallback? onSignedOut, onSurveyFinished;
  final bool openSurveyOnStart;

  const AppShell({
    super.key, this.initialTab = 0, this.api, this.socket, this.authSession, this.location,
    this.liveLocation, this.audioPlayer, this.offlineQueue, this.onSignedOut,
    this.onSurveyFinished, this.openSurveyOnStart = false,
  });

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  late int _index;
  late final AppShellServices _services;
  final _eventNotifier = AppEventNotificationListener();
  final _alertsSpotlight = ValueNotifier<ResolvedTicketSpotlightRequest?>(null);
  bool _surveyPrompted = false, _isPhoneDummyOpen = false;
  int _spotlightSeq = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _index = widget.initialTab.clamp(0, 4).toInt();
    _services = AppShellServices(
      api: widget.api, socket: widget.socket, authSession: widget.authSession, location: widget.location,
      liveLocation: widget.liveLocation, audioPlayer: widget.audioPlayer, offlineQueue: widget.offlineQueue,
    );
    _services.coherence.onTerminalBanner = (p) => _eventNotifier.dispatchLocal(p, onNotify: _showInAppBanner);
    _eventNotifier.attach(
      socket: _services.socket, authSession: _services.authSession,
      lookupIncident: (id) => _services.coherence.recentIncidents.where((inc) => inc.id == id).firstOrNull,
      isOwnIncident: (id) {
        final uid = _services.authSession.currentSession?.userId.trim() ?? '';
        return uid.isNotEmpty && _services.coherence.recentIncidents.any((inc) => inc.id == id && inc.reporterRef?.trim() == uid);
      },
      onNotify: _showInAppBanner,
    );
    readSosDevicePrefs();
    _services.bootstrap(() => mounted);
    _scheduleSurveyPromptIfNeeded();
    HomeWidgetPlatformBridge.attachPopupHandler((popup) => _openPhoneDummyHome(initialPopup: popup));
  }

  void _showInAppBanner(InAppEventBannerPayload payload) {
    if (!mounted || _isPhoneDummyOpen) return;
    _eventNotifier.showBanner(context, payload, onViewResolved: payload.isCancelled ? null : _startResolvedSpotlight);
  }

  void _startResolvedSpotlight(InAppEventBannerPayload payload) {
    if (!mounted || payload.isCancelled) return;
    final reqId = ++_spotlightSeq, alreadyOnAlerts = _index == 1;
    if (!alreadyOnAlerts) setState(() => _index = 1);
    _alertsSpotlight.value = ResolvedTicketSpotlightRequest(
      incidentId: payload.incidentId, incidentSnapshot: payload.incidentSnapshot,
      alreadyOnAlertsPage: alreadyOnAlerts, requestId: reqId,
    );
  }

  Future<void> _openPhoneDummyHome({String? initialPopup}) async {
    if (!mounted) return;
    _isPhoneDummyOpen = true;
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (ctx) => PhoneDummyRouteHost(
          api: _services.api, authSession: _services.authSession, sharedServices: _services,
          initialPopup: initialPopup, onOpenCommensysApp: () => Navigator.of(ctx).maybePop(),
        ),
      ));
    } finally { _isPhoneDummyOpen = false; }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _services.widgetNotifications.handleAppResumed();
      _services.calls.handleAppResumed();
    }
  }

  void _scheduleSurveyPromptIfNeeded() {
    final session = _services.authSession.currentSession;
    if (_surveyPrompted || session == null || (!widget.openSurveyOnStart && !session.shouldPromptSurvey)) return;
    _surveyPrompted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final saved = await showInAppSurveyDialog(context, authSession: _services.authSession, mandatory: session.shouldPromptSurvey);
      if (!mounted) return;
      if (saved == true) await _services.coherence.hydrateInitialIncidents();
      widget.onSurveyFinished?.call();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _services.coherence.onTerminalBanner = null;
    _alertsSpotlight.dispose(); _eventNotifier.dispose(); _services.dispose();
    super.dispose();
  }

  void _completeSignOut() {
    _services.liveLocation.stopPolling();
    if (!mounted) return;
    if (widget.onSignedOut != null) { widget.onSignedOut!(); } else { Navigator.of(context).pushReplacementNamed('/auth'); }
  }

  Future<void> _handleSignOut() async { _services.liveLocation.stopPolling(); await _services.authSession.signOut(); _completeSignOut(); }

  @override
  Widget build(BuildContext context) => AppShellReporterView(
    index: _index, alertsSpotlight: _alertsSpotlight,
    onTabSelected: (i) { if (i != 1) _spotlightSeq++; setState(() => _index = i); },
    onOpenPhoneDummyHome: _openPhoneDummyHome,
    services: _services, onSignOut: _handleSignOut, onSettingsSignedOut: _completeSignOut,
  );
}
