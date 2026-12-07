import 'package:flutter/material.dart';

import '../services/auth_session_service.dart';
import 'auth/auth_form_switcher.dart';
import 'auth/auth_input_security.dart';
import 'auth/auth_scaffold_shell.dart';
import 'auth/auth_screen_controller.dart';
import 'auth/auth_splash_view.dart';

/// Keep indices 0..3 fixed because AuthScreenController maps step index 3 -> checkEmail.
enum AuthStep { splash, signIn, signUp, checkEmail, welcome, forgotPassword, chooseNewPassword, verifyCurrentPassword }

class AuthScreen extends StatefulWidget {
  final VoidCallback onAuthenticated;
  final AuthSessionService? authSession;
  final AuthStep initialStep;
  final List<TestAccountPreset>? quickFillPresets;
  final bool initialRequireEmailOtpOnSignIn;
  final String? initialResetToken;
  final String? initialResetEmail;
  final VoidCallback? onMagicResetHandled;

  const AuthScreen({
    super.key, required this.onAuthenticated, this.authSession,
    this.initialStep = AuthStep.splash, this.quickFillPresets, this.initialRequireEmailOtpOnSignIn = false,
    this.initialResetToken, this.initialResetEmail, this.onMagicResetHandled,
  });

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> with TickerProviderStateMixin {
  late AuthStep _currentStep = (widget.initialResetToken != null && widget.initialResetToken!.trim().isNotEmpty)
      ? AuthStep.chooseNewPassword
      : widget.initialStep;
  bool _reverseSlide = false;
  late final AuthScreenController _ctrl;
  late final AnimationController _cursorBlinkController;
  late final AnimationController _slideController;
  late final Animation<Offset> _slideAnimation;
  late final Animation<double> _fadeAnimation;

  static int _slideRank(AuthStep s) => switch (s) {
    AuthStep.splash => 0, AuthStep.welcome => 1, AuthStep.signIn => 2,
    AuthStep.signUp => 3, AuthStep.verifyCurrentPassword => 4, AuthStep.forgotPassword => 5, AuthStep.checkEmail => 6, AuthStep.chooseNewPassword => 7,
  };

  @override
  void initState() {
    super.initState();
    _ctrl = AuthScreenController(
      authSession: widget.authSession, onAuthenticated: widget.onAuthenticated,
      onSwitchToStep: (idx) => _setStep(AuthStep.values[idx], scrub: false),
      loginWithEmailOtp: widget.initialRequireEmailOtpOnSignIn,
    );
    final initResetTok = widget.initialResetToken?.trim() ?? '';
    if (initResetTok.isNotEmpty) {
      _ctrl.passwordResetToken = initResetTok;
      final initResetEmail = widget.initialResetEmail?.trim() ?? '';
      if (initResetEmail.isNotEmpty) {
        _ctrl.controllers.email.text = initResetEmail;
        _ctrl.controllers.username.text = initResetEmail;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ctrl.validateInitialResetToken();
      });
    } else if (widget.initialStep == AuthStep.verifyCurrentPassword) {
      _ctrl.cameFromVerifyCurrent = true;
      final sess = widget.authSession?.currentSession;
      if (sess != null) {
        _ctrl.controllers.email.text = sess.email ?? '';
        _ctrl.controllers.username.text = sess.username.isNotEmpty ? sess.username : (sess.email ?? '');
      }
    }
    _cursorBlinkController = AnimationController(vsync: this, duration: const Duration(milliseconds: 600), value: 1.0);
    _slideController = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));
    _slideAnimation = Tween<Offset>(begin: const Offset(0, 0.04), end: Offset.zero).animate(CurvedAnimation(parent: _slideController, curve: Curves.easeOutCubic));
    _fadeAnimation = CurvedAnimation(parent: _slideController, curve: Curves.easeOut);
    if (_currentStep != AuthStep.splash) _slideController.value = 1.0;
  }

  void _handleBackFromVerifyCurrent() {
    if (widget.authSession?.changePasswordFlow.value == true) { widget.authSession!.exitInAppChangePassword(); return; }
    if (Navigator.of(context).canPop()) { Navigator.of(context).pop(); return; }
    _setStep(AuthStep.signIn);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncCursorTicker();
  }

  void _syncCursorTicker() {
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final active = _currentStep == AuthStep.checkEmail && !reduced && !_ctrl.isOtpVerified;
    if (active) {
      if (!_cursorBlinkController.isAnimating) _cursorBlinkController.repeat(reverse: true);
    } else if (_cursorBlinkController.isAnimating || _cursorBlinkController.value != 1.0) {
      _cursorBlinkController.stop();
      _cursorBlinkController.value = 1.0;
    }
  }

  void _setStep(AuthStep step, {bool scrub = true}) {
    if (!mounted) return;
    final fromSplash = _currentStep == AuthStep.splash;
    final leavingMagicReset = _currentStep == AuthStep.chooseNewPassword && step != AuthStep.chooseNewPassword;
    _reverseSlide = _slideRank(step) < _slideRank(_currentStep);
    setState(() => _currentStep = step);
    _syncCursorTicker();
    _ctrl.mutate(() {
      if (scrub) {
        _ctrl.scrubSensitiveOnStepSwitch(clearBarePhonePrefix: step == AuthStep.signIn);
      } else if (step != AuthStep.forgotPassword) {
        _ctrl.errorMessage = null;
      }
    });
    if (leavingMagicReset) widget.onMagicResetHandled?.call();
    if (fromSplash) { _slideController.forward(from: 0.0); } else { _slideController.value = 1.0; }
  }

  @override
  void dispose() { _cursorBlinkController.dispose(); _slideController.dispose(); _ctrl.dispose(); super.dispose(); }

  void _handleSystemBack() {
    switch (_currentStep) {
      case AuthStep.verifyCurrentPassword:
        _handleBackFromVerifyCurrent();
      case AuthStep.forgotPassword:
        _setStep(_ctrl.cameFromVerifyCurrent ? AuthStep.verifyCurrentPassword : AuthStep.signIn);
      case AuthStep.checkEmail:
        _setStep(_ctrl.otpPurpose == 'register' ? AuthStep.signUp : AuthStep.signIn, scrub: false);
      case AuthStep.chooseNewPassword:
        _setStep(AuthStep.signIn);
      case AuthStep.signIn:
      case AuthStep.signUp:
        widget.authSession?.exitInAppChangePassword();
        _setStep(AuthStep.welcome);
      case AuthStep.splash:
      case AuthStep.welcome:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_currentStep == AuthStep.splash) return AuthSplashView(onSkipSplash: () => _setStep(AuthStep.welcome));
    return PopScope(
      canPop: _currentStep == AuthStep.welcome,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleSystemBack();
      },
      child: ListenableBuilder(
        listenable: _ctrl,
        builder: (context, _) {
          if (_currentStep == AuthStep.checkEmail && _ctrl.isOtpVerified && _cursorBlinkController.isAnimating) {
            _cursorBlinkController.stop(); _cursorBlinkController.value = 1.0;
          }
          return AuthScaffoldShell(
          slideAnimation: _slideAnimation, fadeAnimation: _fadeAnimation,
          topAligned: _currentStep == AuthStep.welcome, reverseTransition: _reverseSlide,
          child: buildAuthStepForm(
            stepIndex: _currentStep.index, controllers: _ctrl.controllers,
            errorMessage: _ctrl.errorMessage, statusMessage: _ctrl.statusMessage,
            isSubmitting: _ctrl.isSubmitting, otpCode: _ctrl.otpCode, isOtpVerified: _ctrl.isOtpVerified,
            isEmailAuthEnabled: _ctrl.emailAuthEnabled, devOtpHint: _ctrl.devOtpHint,
            devResetToken: _ctrl.devResetToken, onOpenDevMagicResetLink: _ctrl.handleOpenDevMagicResetLink,
            otpPurpose: _ctrl.otpPurpose,
            resetToken: _ctrl.passwordResetToken, apiClient: widget.authSession?.api, cursorBlinkController: _cursorBlinkController,
            onSignIn: () => AuthInputSecurity.submitGuarded(_ctrl, isSignUp: false),
            onSignUp: () => AuthInputSecurity.submitGuarded(_ctrl, isSignUp: true),
            onSwitchToSignUp: () => _setStep(AuthStep.signUp), onSwitchToSignIn: () => _setStep(AuthStep.signIn),
            onForgotPassword: () {
              if (_currentStep != AuthStep.verifyCurrentPassword) _ctrl.cameFromVerifyCurrent = false;
              _setStep(AuthStep.forgotPassword);
            },
            onRequestPasswordReset: _ctrl.handleRequestPasswordReset,
            onVerifyCurrentPassword: _ctrl.handleVerifyCurrentPassword,
            onBackFromVerifyCurrent: _handleBackFromVerifyCurrent,
            onBackToVerifyCurrent: () => _setStep(AuthStep.verifyCurrentPassword),
            cameFromVerifyCurrent: _ctrl.cameFromVerifyCurrent,
            onCompletePasswordReset: _ctrl.handleCompletePasswordReset,
            onBackToWelcome: () { widget.authSession?.exitInAppChangePassword(); _setStep(AuthStep.welcome); },
            onSelectPreset: (p) => _ctrl.mutate(() { _ctrl.controllers.applyPreset(p); _ctrl.errorMessage = null; }),
            presets: widget.quickFillPresets, loginWithEmailOtp: _ctrl.loginWithEmailOtp,
            onToggleEmailOtp: (v) => _ctrl.mutate(() => _ctrl.loginWithEmailOtp = v),
            onOtpDigit: _ctrl.handleOtpDigit, onResendOtp: _ctrl.handleResendOtp,
            onOtpBackspace: () {
              if (!_ctrl.isOtpVerified && _ctrl.otpCode.isNotEmpty) {
                _ctrl.mutate(() => _ctrl.otpCode = _ctrl.otpCode.substring(0, _ctrl.otpCode.length - 1));
              }
            },
          ),
        );
      },
      ),
    );
  }
}
