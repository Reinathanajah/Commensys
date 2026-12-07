import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/app_error_logger.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/shell/app_shell_services.dart';
import 'package:flutter/material.dart';

import '../screens/phone_dummy/phone_dummy_home_screen.dart';

/// Live route host for `/widget-home` wiring Page HP Dummy & the Real Widget to the shared Commensys services.
class PhoneDummyRouteHost extends StatefulWidget {
  final ApiClient api;
  final AuthSessionService authSession;
  final AppShellServices? sharedServices;
  final String? initialPopup;
  final VoidCallback? onOpenCommensysApp;

  const PhoneDummyRouteHost({
    super.key,
    required this.api,
    required this.authSession,
    this.sharedServices,
    this.initialPopup,
    this.onOpenCommensysApp,
  });

  @override
  State<PhoneDummyRouteHost> createState() => _PhoneDummyRouteHostState();
}

class _PhoneDummyRouteHostState extends State<PhoneDummyRouteHost> {
  late final bool _ownsServices = widget.sharedServices == null;
  late final AppShellServices _services =
      widget.sharedServices ?? AppShellServices(api: widget.api, authSession: widget.authSession);

  @override
  void initState() {
    super.initState();
    if (!_ownsServices) {
      widget.authSession.sessionListenable.addListener(_handleSharedSessionChange);
    } else {
      _bootstrapOwnedServices();
    }
  }

  void _handleSharedSessionChange() {
    if (!mounted || widget.authSession.isAuthenticated) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.authSession.isAuthenticated) {
        Navigator.of(context).maybePop();
      }
    });
  }

  Future<void> _bootstrapOwnedServices() async {
    if (!widget.authSession.isAuthenticated) {
      try { await widget.authSession.restoreSession(); } on Exception catch (err) { recordHandledError('PhoneDummyBoot', err); }
    }
    if (!mounted) return;
    await _services.bootstrap(() => mounted);
    if (mounted && widget.authSession.isAuthenticated) {
      await _services.widgetNotifications.syncFromBackend(silent: true);
    }
  }

  @override
  void dispose() {
    if (!_ownsServices) {
      widget.authSession.sessionListenable.removeListener(_handleSharedSessionChange);
    } else {
      _services.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PhoneDummyHomeScreen(
      api: _services.api,
      authSession: _services.authSession,
      liveLocation: _services.liveLocation,
      coherence: _services.coherence,
      relations: _services.relations,
      socket: _services.socket,
      notificationController: _services.widgetNotifications,
      calls: _services.calls,
      initialPopup: widget.initialPopup,
      onOpenCommensysApp: widget.onOpenCommensysApp,
    );
  }
}
