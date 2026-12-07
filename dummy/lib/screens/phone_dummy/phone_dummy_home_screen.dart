import 'dart:async';

import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/calls/call_models.dart';
import 'package:commencys/services/calls/call_signaling_controller.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/notifications/home_widget_platform_bridge.dart';
import 'package:commencys/services/notifications/widget_notification_controller.dart';
import 'package:commencys/services/relations/user_relations_controller.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/calls/call_overlay_host.dart';
import 'package:commencys/widgets/calls/call_page_exit_item.dart';
import 'package:commencys/widgets/home_widget/commensys_pinched_widget.dart';
import 'package:commencys/widgets/home_widget/widget_notification_box_popup.dart';
import 'package:commencys/widgets/home_widget/widget_quick_sos_popup.dart';
import 'package:flutter/material.dart';

import 'phone_dummy_account_sheet.dart';
import 'phone_dummy_apps_grid.dart';
import 'phone_dummy_embedded_app.dart';
import 'phone_dummy_home_banners.dart';
import 'phone_dummy_lock_screen.dart';
import 'phone_dummy_notification_shade.dart';
import 'phone_dummy_status_bar.dart';

enum PhoneDeviceMode { lockScreen, homeScreen, commensysApp }

/// Isolated real-wired Mobile Device Shell Emulator (Lock Screen, Home Screen, Pull-Down Shade, & Live App).
class PhoneDummyHomeScreen extends StatefulWidget {
  final ApiClient? api;
  final AuthSessionService? authSession;
  final LiveLocationController? liveLocation;
  final ReporterCoherenceController? coherence;
  final UserRelationsController? relations;
  final CoordinationSocket? socket;
  final WidgetNotificationController? notificationController;
  final CallSignalingController? calls;
  final VoidCallback? onOpenCommensysApp;
  final String? initialPopup;
  final PhoneDeviceMode initialMode;

  const PhoneDummyHomeScreen({
    super.key,
    this.api,
    this.authSession,
    this.liveLocation,
    this.coherence,
    this.relations,
    this.socket,
    this.notificationController,
    this.calls,
    this.onOpenCommensysApp,
    this.initialPopup,
    this.initialMode = PhoneDeviceMode.homeScreen,
  });

  @override
  State<PhoneDummyHomeScreen> createState() => _PhoneDummyHomeScreenState();
}

class _PhoneDummyHomeScreenState extends State<PhoneDummyHomeScreen> with WidgetsBindingObserver {
  late final bool _ownsController = widget.notificationController == null;
  late final WidgetNotificationController _notifController = widget.notificationController ??
      WidgetNotificationController(
        api: widget.api,
        authSession: widget.authSession,
        relations: widget.relations,
        syncInterval: const Duration(seconds: 3),
      );
  late PhoneDeviceMode _mode = widget.initialMode;
  bool _shadeOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _notifController.onOpenEnvelopeRequested = _openNotificationPopup;
    _notifController.attachRealtime(socket: widget.socket, enablePolling: widget.api != null);
    unawaited(_notifController.syncFromBackend());
    HomeWidgetPlatformBridge.attachPopupHandler(_handlePopupRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumeInitialPopup());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _notifController.handleAppResumed();
      widget.calls?.handleAppResumed();
    }
  }

  Future<void> _consumeInitialPopup() async {
    final target = widget.initialPopup ?? await HomeWidgetPlatformBridge.consumeInitialPopup();
    if (!mounted || target == null || target.isEmpty) return;
    _handlePopupRequest(target);
  }

  void _handlePopupRequest(String popup) {
    if (!mounted) return;
    if (popup == 'notifications') {
      _openNotificationPopup();
    } else if (popup == 'quick_sos') {
      _openQuickSosPopup();
    }
  }

  Future<void> _openNotificationPopup() => openWidgetNotificationBoxPopup(context, controller: _notifController);

  Future<void> _openQuickSosPopup() => openWidgetQuickSosPopup(
    context,
    api: widget.api,
    authSession: widget.authSession,
    liveLocation: widget.liveLocation,
    coherence: widget.coherence,
    notificationController: _notifController,
  );

  void _openMainApp() {
    widget.calls?.handleAppForegrounded();
    if (widget.calls?.isMinimized == true) widget.calls?.expandCall();
    if (widget.onOpenCommensysApp != null) {
      widget.onOpenCommensysApp!();
      return;
    }
    setState(() {
      _shadeOpen = false;
      _mode = PhoneDeviceMode.commensysApp;
    });
  }

  void _lockDevice() => setState(() {
    _shadeOpen = false;
    _mode = PhoneDeviceMode.lockScreen;
  });

  void _unlockDevice() => setState(() => _mode = PhoneDeviceMode.homeScreen);

  void _returnHomeFromApp() {
    widget.calls?.handleAppBackgrounded();
    setState(() {
      _shadeOpen = false;
      _mode = PhoneDeviceMode.homeScreen;
    });
  }

  void _openAccountSheet() {
    final auth = widget.authSession;
    if (auth == null) return;
    openPhoneDummyAccountSheet(
      context,
      authSession: auth,
      onSignedIn: () {
        unawaited(_notifController.syncFromBackend(silent: true));
        widget.calls?.handleAppResumed();
      },
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HomeWidgetPlatformBridge.detachPopupHandler(_handlePopupRequest);
    if (_notifController.onOpenEnvelopeRequested == _openNotificationPopup) {
      _notifController.onOpenEnvelopeRequested = null;
    }
    if (_ownsController) _notifController.dispose();
    super.dispose();
  }

  Widget _buildStatusBar(Listenable liveListenable) {
    return ListenableBuilder(
      listenable: liveListenable,
      builder: (_, __) {
        return PhoneDummyStatusBar(
          trayCount: _notifController.osTrayMessages.length,
          isCallRinging: widget.calls?.phase == CallPhase.ringingIn,
          onToggleShade: () => setState(() => _shadeOpen = !_shadeOpen),
          onLockDevice: _lockDevice,
        );
      },
    );
  }

  Widget _buildHomeSurface(Listenable liveListenable) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0F172A), Color(0xFF1E293B), Color(0xFF0B1120)],
        ),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildStatusBar(liveListenable),
                  const SizedBox(height: 10),
                  ListenableBuilder(
                    listenable: liveListenable,
                    builder: (_, __) {
                      final callRinging = widget.calls?.phase == CallPhase.ringingIn;
                      return PhoneDummyHomeBanners(
                        activeMessage: _notifController.activeBannerMessage,
                        showEnvelopeBanner: !callRinging && !_shadeOpen,
                        onOpenEnvelope: _openNotificationPopup,
                        onDismissEnvelope: _notifController.dismissBanner,
                      );
                    },
                  ),
                  CallPageExitItem(
                    direction: CallExitDirection.left,
                    order: 0,
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: ListenableBuilder(
                        listenable: _notifController,
                        builder: (_, __) => CommensysPinchedWidget(
                          hasUnreadNotification: _notifController.hasUnreadDot,
                          onNotificationTap: _openNotificationPopup,
                          onQuickSosTap: _openQuickSosPopup,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Expanded(
                    child: CallPageExitItem(
                      direction: CallExitDirection.right,
                      order: 1,
                      child: SingleChildScrollView(child: PhoneDummyAppsGrid(onOpenCommensysApp: _openMainApp)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmbeddedAppSurface(Listenable liveListenable) => PhoneDummyEmbeddedApp(
    statusBar: _buildStatusBar(liveListenable),
    liveListenable: liveListenable,
    api: widget.api,
    socket: widget.socket,
    authSession: widget.authSession,
    liveLocation: widget.liveLocation,
    onReturnHome: _returnHomeFromApp,
    onAuthStateChanged: () => setState(() {}),
  );

  @override
  Widget build(BuildContext context) {
    final liveListenable = Listenable.merge([
      _notifController,
      if (widget.calls != null) widget.calls!,
      if (widget.authSession != null) widget.authSession!.sessionListenable,
      if (widget.socket != null) widget.socket!.connectionState,
    ]);
    final isInApp = _mode == PhoneDeviceMode.commensysApp;
    final isLocked = _mode == PhoneDeviceMode.lockScreen;

    return CallOverlayHost(
      calls: widget.calls,
      preferHeadsUpIncoming: !isInApp,
      suppressIncomingOverlay: isLocked,
      suppressAllOverlays: isInApp,
      isOutsideApp: !isInApp,
      onReturnFromBackgroundCall: _openMainApp,
      child: Scaffold(
        key: const Key('phone_dummy_home_screen'),
        body: Stack(
          children: [
            if (isLocked)
              ListenableBuilder(
                listenable: liveListenable,
                builder: (_, __) => PhoneDummyLockScreen(
                  trayMessages: _notifController.osTrayMessages,
                  calls: widget.calls,
                  onUnlock: _unlockDevice,
                  onOpenEnvelope: _openNotificationPopup,
                  onClearAll: _notifController.clearOsTray,
                ),
              )
            else if (isInApp)
              _buildEmbeddedAppSurface(liveListenable)
            else
              _buildHomeSurface(liveListenable),
            if (_shadeOpen && !isLocked)
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: liveListenable,
                  builder: (_, __) => PhoneDummyNotificationShade(
                    trayMessages: _notifController.osTrayMessages,
                    calls: widget.calls,
                    username: widget.authSession?.currentSession?.username,
                    onClose: () => setState(() => _shadeOpen = false),
                    onOpenEnvelope: _openNotificationPopup,
                    onClearAll: _notifController.clearOsTray,
                    onSwitchAccount: () {
                      setState(() => _shadeOpen = false);
                      _openAccountSheet();
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
