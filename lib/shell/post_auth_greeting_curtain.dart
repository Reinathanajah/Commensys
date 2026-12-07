import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/auth_session_service.dart';
import '../services/config/startup_timeout.dart';
import '../theme/app_tokens.dart';
import '../widgets/auth/widgets/commensys_canvas_backdrop.dart';

/// Post-auth kinetic greeting curtain typing 'Welcome Back, <Display Name>' or 'Welcome, <Display Name>'
/// before starting the loading buffer after the final character and fading into the app shell.
class PostAuthGreetingCurtain extends StatefulWidget {
  final AuthEntryOrigin entryOrigin;
  final String displayName;
  final VoidCallback onFinished;

  const PostAuthGreetingCurtain({super.key, required this.entryOrigin, this.displayName = '', required this.onFinished});

  @override
  State<PostAuthGreetingCurtain> createState() => _PostAuthGreetingCurtainState();
}

class _PostAuthGreetingCurtainState extends State<PostAuthGreetingCurtain> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fadeOut;
  Timer? _watchdogTimer;
  bool _completed = false;
  bool _started = false;

  String get _greeting {
    final base = widget.entryOrigin == AuthEntryOrigin.register ? 'Welcome' : 'Welcome Back';
    final clean = widget.displayName.trim();
    return clean.isEmpty ? base : '$base, $clean';
  }

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200))..addStatusListener(_onStatus);
    _fadeOut = Tween<double>(begin: 1.0, end: 0.0).animate(CurvedAnimation(parent: _controller, curve: const Interval(0.86, 1.00, curve: Curves.easeOut)));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reducedMotion || widget.entryOrigin == AuthEntryOrigin.none) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _finish());
    } else {
      if (!isTestBindingRuntime) _watchdogTimer = Timer(const Duration(milliseconds: 2500), _finish);
      _controller.forward();
    }
  }

  void _onStatus(AnimationStatus status) { if (status == AnimationStatus.completed) _finish(); }

  void _finish() {
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    if (_completed || !mounted) return;
    _completed = true;
    widget.onFinished();
  }

  @override
  void dispose() {
    _watchdogTimer?.cancel();
    _controller.removeStatusListener(_onStatus);
    _controller.dispose();
    super.dispose();
  }

  Widget _buildContent(String full, double fontSize) {
    final typeFrac = ((_controller.value - 0.10) / 0.48).clamp(0.0, 1.0);
    final visibleChars = (full.length * typeFrac).floor().clamp(0, full.length);
    // Buffer spinner only reveals and rotates strictly after the final character is typed.
    final typingDone = visibleChars >= full.length && full.isNotEmpty;
    final bufferFrac = typingDone ? ((_controller.value - 0.58) / 0.28).clamp(0.0, 1.0) : 0.0;
    final bufferOpacity = typingDone ? (bufferFrac / 0.20).clamp(0.0, 1.0) : 0.0;
    final bufferAngle = typingDone ? bufferFrac * 3.0 * math.pi : 0.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                full.substring(0, visibleChars),
                key: const Key('post-auth-greeting-text'),
                textAlign: TextAlign.center,
                softWrap: true,
                style: TextStyle(fontFamily: 'Arial', fontFamilyFallback: AppTokens.fontStack, fontSize: fontSize, fontWeight: FontWeight.w400, color: Colors.white, decoration: TextDecoration.none, letterSpacing: 0.2),
              ),
            ),
            if (typeFrac > 0.0 && !typingDone)
              Container(width: 2.5, height: 28, margin: const EdgeInsets.only(left: 4), color: const Color(0xFF93C5FD)),
          ],
        ),
        const SizedBox(height: 22),
        Opacity(
          key: const Key('post-auth-greeting-buffer'),
          opacity: bufferOpacity,
          child: SizedBox(
            width: 24,
            height: 24,
            child: Transform.rotate(
              angle: bufferAngle,
              child: const CircularProgressIndicator(value: 0.72, strokeWidth: 2.5, color: Color(0xFF93C5FD), backgroundColor: Color(0x28FFFFFF)),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final full = _greeting;
    final fontSize = MediaQuery.sizeOf(context).width < 360 ? 26.0 : 32.0;
    return Semantics(
      liveRegion: true,
      label: full,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _finish,
        child: FadeTransition(
          opacity: _fadeOut,
          child: RepaintBoundary(
            child: CommensysCanvasBackdrop(
              child: SafeArea(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: AnimatedBuilder(animation: _controller, builder: (_, __) => _buildContent(full, fontSize)),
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
