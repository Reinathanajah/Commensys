import 'package:flutter/material.dart';

import '../../services/calls/call_models.dart';
import '../../services/calls/call_signaling_controller.dart';
import '../../theme/app_tokens.dart';
import 'active_call_overlay.dart';
import 'call_scope.dart';
import 'call_system_notification_banner.dart';
import 'incoming_call_overlay.dart';
import 'incoming_call_waiting_banner.dart';
import 'minimized_call_pill.dart';
import 'ongoing_background_call_bar.dart';

/// Mounts global incoming/active WebRTC call screens with graceful fade-in after page elements exit.
class CallOverlayHost extends StatefulWidget {
  final CallSignalingController? calls;
  final bool preferHeadsUpIncoming;
  final bool suppressIncomingOverlay;
  final bool suppressAllOverlays;
  final bool isOutsideApp;
  final VoidCallback? onReturnFromBackgroundCall;
  final Widget child;

  const CallOverlayHost({
    super.key,
    required this.calls,
    this.preferHeadsUpIncoming = false,
    this.suppressIncomingOverlay = false,
    this.suppressAllOverlays = false,
    this.isOutsideApp = false,
    this.onReturnFromBackgroundCall,
    required this.child,
  });

  @override
  State<CallOverlayHost> createState() => _CallOverlayHostState();
}

class _CallOverlayHostState extends State<CallOverlayHost>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final OverlayPortalController _portal = OverlayPortalController();
  late final AnimationController _fadeCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    reverseDuration: const Duration(milliseconds: 220),
  );
  bool _portalSyncScheduled = false;
  bool _expandedIncomingBanner = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fadeCtrl.addStatusListener(_onFadeStatus);
    widget.calls?.addListener(_onCallsChanged);
    _schedulePortalSync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = widget.calls;
    if (c == null) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      c.handleAppBackgrounded();
    } else if (state == AppLifecycleState.resumed) {
      c.handleAppForegrounded();
    }
  }

  @override
  void didUpdateWidget(covariant CallOverlayHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.calls != widget.calls) {
      oldWidget.calls?.removeListener(_onCallsChanged);
      widget.calls?.addListener(_onCallsChanged);
      _schedulePortalSync();
    }
  }

  void _onFadeStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted && !(widget.calls?.isUiVisible ?? false) && _portal.isShowing) {
      _portal.hide();
    }
  }

  void _onCallsChanged() {
    if (widget.calls?.phase != CallPhase.ringingIn && _expandedIncomingBanner) {
      _expandedIncomingBanner = false;
    }
    _schedulePortalSync();
    final msg = widget.calls?.errorMessage;
    if (msg != null && msg.isNotEmpty && mounted) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.showSnackBar(SnackBar(content: Text(msg), backgroundColor: AppTokens.p1Fill));
      widget.calls?.clearError();
    }
  }

  void _schedulePortalSync() {
    if (_portalSyncScheduled) return;
    _portalSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _portalSyncScheduled = false;
      if (!mounted) return;
      final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      final shouldShow = widget.calls?.isUiVisible ?? false;
      if (shouldShow) {
        if (!_portal.isShowing) _portal.show();
        if (disableAnim) {
          _fadeCtrl.value = 1.0;
        } else {
          _fadeCtrl.forward();
        }
      } else if (_portal.isShowing) {
        if (disableAnim) {
          _fadeCtrl.value = 0.0;
          _portal.hide();
        } else {
          _fadeCtrl.reverse();
        }
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _fadeCtrl.removeStatusListener(_onFadeStatus);
    _fadeCtrl.dispose();
    widget.calls?.removeListener(_onCallsChanged);
    super.dispose();
  }

  Widget? _buildWaitingBanner(CallSignalingController c) {
    final waiting = c.waitingIncomingCall;
    if (waiting == null) return null;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: IncomingCallWaitingBanner(
        session: waiting,
        onDecline: c.declineWaitingCall,
        onAcceptAndSwitch: c.acceptWaitingCall,
      ),
    );
  }

  Widget _buildHeadsUpOverlay(
    CallSignalingController c,
    CallSessionInfo s,
    Animation<double> enterFade,
    Widget? waitingBanner,
  ) {
    return Stack(
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                  child: FadeTransition(
                    opacity: enterFade,
                    child: CallSystemNotificationBanner(
                      session: s,
                      onAccept: c.acceptIncomingCall,
                      onDecline: c.endOrRejectCall,
                      onTapBody: () => setState(() => _expandedIncomingBanner = true),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (waitingBanner != null) waitingBanner,
      ],
    );
  }

  Widget _buildMinimizedOverlay(BuildContext context, CallSignalingController c, Widget? waitingBanner) {
    final topSafe = MediaQuery.paddingOf(context).top;
    return Stack(
      children: [
        Positioned(top: topSafe + 12, right: 12, child: MinimizedCallPill(signaling: c)),
        if (waitingBanner != null) waitingBanner,
      ],
    );
  }

  Widget _buildOutsideAppBarOverlay(CallSignalingController c, Widget? waitingBanner) {
    return Stack(
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: OngoingBackgroundCallBar(
            signaling: c,
            onReturnToCall: widget.onReturnFromBackgroundCall,
          ),
        ),
        if (waitingBanner != null) waitingBanner,
      ],
    );
  }

  Widget _buildFullScreenOverlay(
    CallSignalingController c,
    CallSessionInfo? s,
    bool isRingingIn,
    Animation<double> enterFade,
    Animation<double> enterScale,
    Widget? waitingBanner,
  ) {
    final content = s == null
        ? const SizedBox.shrink()
        : (isRingingIn
            ? IncomingCallOverlay(session: s, signaling: c, onAccept: c.acceptIncomingCall, onDecline: c.endOrRejectCall)
            : ActiveCallOverlay(signaling: c));
    return Stack(
      children: [
        if (s != null)
          Positioned.fill(
            child: FadeTransition(
              opacity: enterFade,
              child: ScaleTransition(scale: enterScale, child: content),
            ),
          ),
        if (waitingBanner != null) waitingBanner,
      ],
    );
  }

  Widget _resolveOverlayWidget(
    BuildContext context,
    CallSignalingController c,
    Animation<double> enterFade,
    Animation<double> enterScale,
  ) {
    final s = c.activeCall;
    final waitingBanner = _buildWaitingBanner(c);
    if (widget.suppressAllOverlays || !c.isUiVisible || (s == null && waitingBanner == null)) {
      return const SizedBox.shrink();
    }
    final isRingingIn = s != null && c.phase == CallPhase.ringingIn;
    if (isRingingIn && widget.suppressIncomingOverlay && waitingBanner == null) return const SizedBox.shrink();
    if (isRingingIn && widget.preferHeadsUpIncoming && !_expandedIncomingBanner) {
      return _buildHeadsUpOverlay(c, s, enterFade, waitingBanner);
    }
    if (s != null && !isRingingIn && widget.isOutsideApp) {
      return _buildOutsideAppBarOverlay(c, waitingBanner);
    }
    if (s != null && c.isMinimized && !isRingingIn) {
      return _buildMinimizedOverlay(context, c, waitingBanner);
    }
    return _buildFullScreenOverlay(c, s, isRingingIn, enterFade, enterScale, waitingBanner);
  }

  Widget _buildOverlayContent(BuildContext context) {
    final c = widget.calls;
    if (c == null) return const SizedBox.shrink();
    final enterFade = CurvedAnimation(
      parent: _fadeCtrl,
      curve: const Interval(0.32, 1.0, curve: Curves.easeOutCubic),
      reverseCurve: Curves.easeInCubic,
    );
    final enterScale = Tween<double>(begin: 0.96, end: 1.0).animate(enterFade);
    return ListenableBuilder(
      listenable: c,
      builder: (ctx, _) => _resolveOverlayWidget(ctx, c, enterFade, enterScale),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallScope(
      controller: widget.calls,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: _buildOverlayContent,
        child: widget.child,
      ),
    );
  }
}
