import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../models/incident.dart';
import '../services/api_client.dart';
import '../services/app_error_logger.dart';
import '../services/auth_session_service.dart';
import '../services/location_service.dart';
import '../services/media_capture_service.dart';
import '../services/offline/offline_submission_queue.dart';
import '../services/websocket_service.dart';
import '../theme/app_tokens.dart';
import '../widgets/auth/widgets/commensys_canvas_backdrop.dart';
import '../widgets/calls/call_page_exit_item.dart';
import 'settings/settings_cards_layout.dart';
import 'settings/settings_location_card.dart';

class SettingsScreen extends StatefulWidget {
  final LocationService location;
  final AuthSessionService? authSession;
  final ApiClient? api;
  final CoordinationSocket? socket;
  final OfflineSubmissionQueue? offlineQueue;
  final MediaCaptureService? mediaService;
  final void Function(Incident incident)? onQueuedSynced;
  final VoidCallback? onSignedOut, onOpenPhoneDummyHome;

  const SettingsScreen({
    super.key, required this.location,
    this.authSession, this.api, this.socket, this.offlineQueue,
    this.mediaService, this.onQueuedSynced, this.onSignedOut, this.onOpenPhoneDummyHome,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with WidgetsBindingObserver {
  LocationPermission? _permission;
  bool? _serviceEnabled;
  String? _message;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshStatus();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshStatus();
  }

  Future<void> _refreshStatus() async {
    setState(() => _loading = true);
    try {
      final p = await widget.location.permissionStatus();
      final e = await widget.location.serviceEnabled();
      if (mounted) setState(() { _permission = p; _serviceEnabled = e; });
    } on Exception catch (err) {
      recordHandledError('SettingsLoc.status', err);
      if (mounted) setState(() => _message = 'Status lokasi tidak dapat dibaca.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _activateLocation() async {
    setState(() { _loading = true; _message = null; });
    try {
      final access = await widget.location.ensurePermission();
      if (mounted) setState(() => _message = resolveSettingsLocationMessage(access));
    } on Exception catch (err) {
      recordHandledError('SettingsLoc.perm', err);
      if (mounted) setState(() => _message = 'Izin lokasi tidak dapat diperiksa.');
    }
    await _refreshStatus();
  }

  Future<void> _openSettings() async {
    final opened = _permission == LocationPermission.deniedForever
        ? await widget.location.openAppSettings()
        : await widget.location.openLocationSettings();
    if (!opened && mounted) setState(() => _message = 'Settings tidak dapat dibuka pada perangkat ini.');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const CallPageExitItem(
          direction: CallExitDirection.left,
          order: 0,
          child: Text('Settings', style: TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w800)),
        ),
        backgroundColor: AppTokens.navyCanvasTop,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: CommensysCanvasBackdrop(
        child: SafeArea(
          child: SettingsCardsLayout(
            authSession: widget.authSession, api: widget.api, socket: widget.socket,
            offlineQueue: widget.offlineQueue, mediaService: widget.mediaService,
            permission: _permission, serviceEnabled: _serviceEnabled, loadingLocation: _loading, locationMessage: _message,
            onActivateLocation: _activateLocation, onOpenLocationSettings: _openSettings,
            onQueuedSynced: widget.onQueuedSynced, onSignedOut: widget.onSignedOut,
            onOpenPhoneDummyHome: widget.onOpenPhoneDummyHome,
          ),
        ),
      ),
    );
  }
}
