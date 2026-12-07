import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../services/app_error_logger.dart';
import '../../services/config/startup_timeout.dart';
import 'auth_intro_painter.dart';

/// Scratch pure-white intro canvas transitioning via smooth radial ink reveal
/// into the primary deep navy to sea-blue surface without stalling the web thread.
class AuthSplashView extends StatefulWidget {
  final VoidCallback onSkipSplash;

  const AuthSplashView({super.key, required this.onSkipSplash});

  @override
  State<AuthSplashView> createState() => _AuthSplashViewState();
}

class _AuthSplashViewState extends State<AuthSplashView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  ui.FragmentProgram? _program;
  Timer? _watchdogTimer;
  bool _completed = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..addStatusListener(_handleStatus);
    if (!kIsWeb) _loadShader();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reducedMotion) {
      _controller.value = 1.0;
      WidgetsBinding.instance.addPostFrameCallback((_) => _finishSplash());
    } else {
      if (!isTestBindingRuntime) _watchdogTimer = Timer(const Duration(milliseconds: 1550), _finishSplash);
      _controller.forward();
    }
  }

  Future<void> _loadShader() async {
    try {
      final loaded = await ui.FragmentProgram.fromAsset(
        'assets/shaders/ink_splash_intro.frag',
      );
      if (mounted) setState(() => _program = loaded);
    } on UnsupportedError catch (err) {
      ignoreExpectedCleanup('AuthSplashShader', err);
    } on AssertionError catch (err) {
      ignoreExpectedCleanup('AuthSplashShader', err);
    } on Exception catch (err) {
      ignoreExpectedCleanup('AuthSplashShader', err);
    }
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _finishSplash();
  }

  void _finishSplash() {
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    if (_completed || !mounted) return;
    _completed = true;
    widget.onSkipSplash();
  }

  @override
  void dispose() {
    _watchdogTimer?.cancel();
    _controller.removeStatusListener(_handleStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: FocusableActionDetector(
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => _finishSplash())},
        child: Semantics(
          button: true,
          label: 'Animasi pembuka Commensys, ketuk untuk masuk ke halaman utama',
          onTap: _finishSplash,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _finishSplash,
            child: RepaintBoundary(
              child: SizedBox.expand(
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, _) => CustomPaint(
                    painter: AuthIntroSplashPainter(progress: _controller.value, shaderProgram: _program),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
