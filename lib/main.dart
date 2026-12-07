import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'screens/auth/auth_magic_link_helper.dart';
import 'screens/auth_screen.dart';
import 'services/api_client.dart';
import 'services/app_config.dart';
import 'services/app_error_logger.dart';
import 'services/auth_session_service.dart';
import 'services/config/startup_timeout.dart';
import 'shell/auth_route_gate_shell.dart';
import 'package:commensys_dummy/shell/phone_dummy_route_host.dart';
import 'theme/app_theme.dart';

SemanticsHandle? _webSemanticsHandle;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (kIsWeb) {
    _webSemanticsHandle ??= SemanticsBinding.instance.ensureSemantics();
  }
  runApp(const CommencysApp());
}

class CommencysApp extends StatefulWidget {
  final String initialRoute;
  final AuthSessionService? authSession;
  @visibleForTesting
  final Duration? bootstrapTimeout;
  @visibleForTesting
  final Uri? initialUriOverride;

  const CommencysApp({
    super.key,
    this.initialRoute = '/',
    this.authSession,
    this.bootstrapTimeout,
    this.initialUriOverride,
  });

  @override
  State<CommencysApp> createState() => _CommencysAppState();
}

class _CommencysAppState extends State<CommencysApp> {
  late final bool _ownsSession = widget.authSession == null;
  late final ApiClient _api = widget.authSession?.api ?? ApiClient();
  late final AuthSessionService _authSession = widget.authSession ?? AuthSessionService(api: _api);
  late bool _initializing = _ownsSession;
  AuthEntryOrigin _activeGreeting = AuthEntryOrigin.none;
  bool _awaitingChooseUsername = false;
  bool _wasAuthenticated = false;
  late MagicResetLinkParams? _pendingMagicReset = parseMagicResetLink(
    widget.initialUriOverride ?? (kIsWeb ? Uri.base : null),
  );

  @override
  void initState() {
    super.initState();
    _wasAuthenticated = _authSession.isAuthenticated;
    _authSession.sessionListenable.addListener(_handleSessionTransition);
    _bootstrapStartup();
  }

  void _handleSessionTransition() {
    if (!mounted) return;
    final session = _authSession.currentSession;
    final isAuthed = session != null && session.accessToken.isNotEmpty;
    if (!isAuthed) {
      _wasAuthenticated = false;
      if (_activeGreeting != AuthEntryOrigin.none || _awaitingChooseUsername) {
        setState(() { _activeGreeting = AuthEntryOrigin.none; _awaitingChooseUsername = false; });
      }
      return;
    }
    if (!_wasAuthenticated) {
      _wasAuthenticated = true;
      if (_authSession.pendingEntryOrigin == AuthEntryOrigin.register) {
        setState(() => _awaitingChooseUsername = true);
      } else if (!session.shouldPromptSurvey && _authSession.pendingEntryOrigin != AuthEntryOrigin.none) {
        setState(() => _activeGreeting = _authSession.consumeAuthEntryOrigin());
      }
    }
  }

  Future<void> _bootstrapStartup() async {
    try {
      final job = Future.wait([AppConfig.loadSavedBaseUrl(), if (_ownsSession) _authSession.restoreSession()]);
      final override = widget.bootstrapTimeout;
      await (override != null ? job.timeout(override) : runWithStartupTimeout(job, const Duration(milliseconds: 600)));
    } on Exception catch (e) {
      recordHandledError('AppBootstrap', e);
    } finally {
      if (mounted && _initializing) setState(() => _initializing = false);
    }
  }

  @override
  void dispose() {
    _authSession.sessionListenable.removeListener(_handleSessionTransition);
    if (_ownsSession) { _authSession.dispose(); _api.dispose(); }
    super.dispose();
  }

  void _handleSurveyFinished() {
    if (!mounted) return;
    if (_authSession.pendingEntryOrigin == AuthEntryOrigin.register) {
      setState(() => _awaitingChooseUsername = true);
    } else if (_authSession.pendingEntryOrigin != AuthEntryOrigin.none) {
      setState(() => _activeGreeting = _authSession.consumeAuthEntryOrigin());
    }
  }

  void _handleChooseUsernameFinished() {
    if (!mounted) return;
    setState(() {
      _awaitingChooseUsername = false;
      if (_authSession.pendingEntryOrigin != AuthEntryOrigin.none) _activeGreeting = _authSession.consumeAuthEntryOrigin();
    });
  }

  Widget _gatedShell({int initialTab = 2, bool openSurveyOnStart = false}) => AuthRouteGateShell(
    initializing: _initializing, api: _api, authSession: _authSession,
    initialTab: initialTab, openSurveyOnStart: openSurveyOnStart,
    awaitingChooseUsername: _awaitingChooseUsername, activeGreeting: _activeGreeting,
    initialMagicReset: _pendingMagicReset,
    onMagicResetHandled: () { if (mounted) setState(() => _pendingMagicReset = null); },
    onAuthenticated: () => setState(() {}),
    onSignedOut: () => setState(() { _activeGreeting = AuthEntryOrigin.none; _awaitingChooseUsername = false; }),
    onSurveyFinished: _handleSurveyFinished,
    onChooseUsernameFinished: _handleChooseUsernameFinished,
    onGreetingFinished: () { if (mounted) setState(() => _activeGreeting = AuthEntryOrigin.none); },
  );

  @override
  Widget build(BuildContext context) {
    final appRoutes = <String, WidgetBuilder>{
      '/': (_) => _gatedShell(),
      '/sos': (_) => _gatedShell(initialTab: 2),
      '/map': (_) => _gatedShell(initialTab: 0),
      '/alerts': (_) => _gatedShell(initialTab: 1),
      '/search-users': (_) => _gatedShell(initialTab: 3),
      '/settings': (_) => _gatedShell(initialTab: 4),
      '/app': (_) => _gatedShell(),
      '/reporter': (_) => _gatedShell(),
      '/survey': (_) => _gatedShell(openSurveyOnStart: true),
      '/widget-home': (_) => PhoneDummyRouteHost(api: _api, authSession: _authSession),
      '/phone-dummy': (_) => PhoneDummyRouteHost(api: _api, authSession: _authSession),
      '/auth': (ctx) => AuthScreen(
        authSession: _authSession,
        initialStep: _pendingMagicReset != null ? AuthStep.chooseNewPassword : AuthStep.splash,
        initialResetToken: _pendingMagicReset?.token,
        initialResetEmail: _pendingMagicReset?.email,
        onMagicResetHandled: () { if (mounted) setState(() => _pendingMagicReset = null); },
        onAuthenticated: () => Navigator.of(ctx).pushReplacementNamed('/'),
      ),
    };
    return MaterialApp(
      title: 'Commensys - P1 SOS Mobile',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.dark,
      initialRoute: (kIsWeb && widget.initialRoute == '/' && Uri.base.path.isNotEmpty) ? Uri.base.path : widget.initialRoute,
      onGenerateInitialRoutes: (initial) {
        final clean = (initial.split('?').first.trim().isEmpty) ? '/' : initial.split('?').first.trim();
        final builder = appRoutes[clean] ?? appRoutes['/']!;
        return [MaterialPageRoute<void>(settings: RouteSettings(name: clean), builder: builder)];
      },
      routes: appRoutes,
    );
  }
}
