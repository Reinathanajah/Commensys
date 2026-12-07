import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';
import 'incoming_call_swipe_painters.dart';

/// Swipe-up (accept) / swipe-down (decline) incoming call handle with 2:1 travel ratio,
/// dual-hemisphere echo (blue top / red bottom), and animated dashed forward arrows.
class IncomingCallSwipeHandle extends StatefulWidget {
  static const double acceptThresholdPx = 76.0;
  static const double declineThresholdPx = 38.0;

  final bool isVideo;
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  final bool animateInTests;

  const IncomingCallSwipeHandle({
    super.key,
    required this.isVideo,
    required this.onAccept,
    required this.onDecline,
    this.animateInTests = false,
  });

  @override
  State<IncomingCallSwipeHandle> createState() => _IncomingCallSwipeHandleState();
}

class _IncomingCallSwipeHandleState extends State<IncomingCallSwipeHandle>
    with SingleTickerProviderStateMixin {
  late final AnimationController _echoCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1650),
  );

  double _dragDy = 0.0;
  bool _committed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final isTest = WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');
    if (disableAnim || (isTest && !widget.animateInTests)) {
      if (_echoCtrl.isAnimating) _echoCtrl.stop();
    } else if (!_echoCtrl.isAnimating) {
      _echoCtrl.repeat();
    }
  }

  @override
  void dispose() {
    _echoCtrl.dispose();
    super.dispose();
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (_committed) return;
    final next = (_dragDy + details.delta.dy).clamp(
      -IncomingCallSwipeHandle.acceptThresholdPx * 1.18,
      IncomingCallSwipeHandle.declineThresholdPx * 1.25,
    );
    setState(() => _dragDy = next);
  }

  void _handleDragEnd(DragEndDetails details) {
    if (_committed) return;
    final velocityY = details.primaryVelocity ?? 0.0;
    if (_dragDy <= -IncomingCallSwipeHandle.acceptThresholdPx || (velocityY < -750 && _dragDy < -24)) {
      _committed = true;
      setState(() => _dragDy = -IncomingCallSwipeHandle.acceptThresholdPx);
      widget.onAccept();
      return;
    }
    if (_dragDy >= IncomingCallSwipeHandle.declineThresholdPx || (velocityY > 550 && _dragDy > 14)) {
      _committed = true;
      setState(() => _dragDy = IncomingCallSwipeHandle.declineThresholdPx);
      widget.onDecline();
      return;
    }
    setState(() => _dragDy = 0.0);
  }

  Color _resolveCircleBg(double acceptProgress, double declineProgress) {
    if (acceptProgress > 0.02) {
      return Color.lerp(Colors.white, AppTokens.royalBlueAccent, acceptProgress)!;
    }
    if (declineProgress > 0.02) {
      return Color.lerp(Colors.white, AppTokens.p1Fill, declineProgress)!;
    }
    return Colors.white;
  }

  Color _resolveIconColor(double acceptProgress, double declineProgress) {
    final active = math.max(acceptProgress, declineProgress);
    return Color.lerp(const Color(0xFF64748B), Colors.white, active)!;
  }

  @override
  Widget build(BuildContext context) {
    final acceptProgress = (_dragDy < 0 ? (-_dragDy / IncomingCallSwipeHandle.acceptThresholdPx) : 0.0).clamp(0.0, 1.0);
    final declineProgress = (_dragDy > 0 ? (_dragDy / IncomingCallSwipeHandle.declineThresholdPx) : 0.0).clamp(0.0, 1.0);
    final circleBg = _resolveCircleBg(acceptProgress, declineProgress);
    final iconColor = _resolveIconColor(acceptProgress, declineProgress);
    final handleIcon = widget.isVideo ? Icons.videocam_rounded : Icons.call_rounded;

    return SizedBox(
      width: 220,
      height: 228,
      child: AnimatedBuilder(
        animation: _echoCtrl,
        builder: (context, _) {
          final phase = _echoCtrl.value;
          final idleShake = (_dragDy == 0.0 && !_committed && phase < 0.28)
              ? math.sin(phase * math.pi * 14) * 1.8
              : 0.0;

          return Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              Positioned(
                top: 8,
                child: Semantics(
                  button: true,
                  label: 'Geser ke atas untuk terima panggilan',
                  child: GestureDetector(
                    key: const Key('incoming_call_accept_btn'),
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onAccept,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
                      child: DashedArrowTrail(
                        key: const Key('incoming_swipe_up_arrows'),
                        pointingUp: true,
                        phase: phase,
                        accent: AppTokens.royalBlueAccent,
                        emphasis: acceptProgress,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                bottom: 8,
                child: Semantics(
                  button: true,
                  label: 'Geser ke bawah untuk tolak panggilan',
                  child: GestureDetector(
                    key: const Key('incoming_call_decline_btn'),
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onDecline,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
                      child: DashedArrowTrail(
                        key: const Key('incoming_swipe_down_arrows'),
                        pointingUp: false,
                        phase: phase,
                        accent: AppTokens.p1Fill,
                        emphasis: declineProgress,
                      ),
                    ),
                  ),
                ),
              ),
              if (_dragDy.abs() < 12)
                IgnorePointer(
                  child: CustomPaint(
                    key: const Key('incoming_call_dual_echo'),
                    size: const Size(124, 124),
                    painter: DualHemisphereEchoPainter(
                      progress: phase,
                      topColor: AppTokens.royalBlueAccent,
                      bottomColor: AppTokens.p1Fill,
                    ),
                  ),
                ),
              Transform.translate(
                offset: Offset(idleShake, _dragDy),
                child: Semantics(
                  slider: true,
                  label: 'Geser ke atas untuk terima, geser ke bawah untuk tolak panggilan',
                  child: GestureDetector(
                    key: const Key('incoming_call_swipe_handle'),
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragUpdate: _handleDragUpdate,
                    onVerticalDragEnd: _handleDragEnd,
                    child: AnimatedContainer(
                      key: const Key('incoming_call_handle_circle'),
                      duration: const Duration(milliseconds: 110),
                      width: 66,
                      height: 66,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: circleBg,
                        border: Border.all(
                          color: acceptProgress > 0.05 || declineProgress > 0.05
                              ? Colors.white.withValues(alpha: 0.35)
                              : const Color(0xFFD1D5DB),
                          width: 2.0,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: (acceptProgress > 0.2
                                    ? AppTokens.royalBlueAccent
                                    : (declineProgress > 0.2 ? AppTokens.p1Fill : Colors.black))
                                .withValues(alpha: 0.42),
                            blurRadius: 18,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Icon(handleIcon, color: iconColor, size: 30),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
