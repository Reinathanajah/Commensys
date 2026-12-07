import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../services/calls/call_models.dart';
import '../../services/calls/call_signaling_controller.dart';
import '../../theme/app_tokens.dart';
import '../auth/widgets/commensys_canvas_backdrop.dart';
import '../profile/commensys_avatar.dart';
import 'incoming_call_swipe_handle.dart';

/// Full-screen In-App incoming call screen:
/// - Voice call: deep navy Commensys backdrop + pulsing caller avatar + swipe up/down handle.
/// - Video call: blur transition -> graceful full-screen front-camera reflection + centered avatar + swipe handle.
class IncomingCallOverlay extends StatefulWidget {
  final CallSessionInfo session;
  final CallSignalingController? signaling;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  const IncomingCallOverlay({
    super.key,
    required this.session,
    this.signaling,
    required this.onAccept,
    required this.onDecline,
  });

  @override
  State<IncomingCallOverlay> createState() => _IncomingCallOverlayState();
}

class _IncomingCallOverlayState extends State<IncomingCallOverlay> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  bool _videoPreviewReady = false;

  @override
  void initState() {
    super.initState();
    _bootVideoPreviewIfNeeded();
  }

  @override
  void didUpdateWidget(covariant IncomingCallOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.callId != widget.session.callId ||
        oldWidget.session.mediaMode != widget.session.mediaMode) {
      _videoPreviewReady = false;
      _bootVideoPreviewIfNeeded();
    }
  }

  void _bootVideoPreviewIfNeeded() {
    if (widget.session.mediaMode != CallMediaMode.video) return;
    final sig = widget.signaling;
    if (sig == null) return;
    unawaited(
      sig.startIncomingVideoPreview().then((ok) {
        if (mounted && ok) {
          setState(() => _videoPreviewReady = true);
        }
      }),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final isTest = WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');
    final isVideo = widget.session.mediaMode == CallMediaMode.video;
    if (disableAnim || isTest || isVideo) {
      if (_pulse.isAnimating) _pulse.stop();
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  Widget _buildBackdropLayer(bool isVideo) {
    if (!isVideo) {
      return const CommensysCanvasBackdrop(child: SizedBox.expand());
    }
    final localPreview = widget.signaling?.rtc.buildLocalVideoView(
      key: const Key('incoming_video_self_preview'),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        ClipRect(
          child: BackdropFilter(
            key: const Key('incoming_video_blur_backdrop'),
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: const ColoredBox(color: Color(0x6E07142E)),
          ),
        ),
        const Opacity(
          opacity: 0.38,
          child: CommensysCanvasBackdrop(child: SizedBox.expand()),
        ),
        if (localPreview != null)
          AnimatedOpacity(
            key: const Key('incoming_video_self_preview_opacity'),
            opacity: _videoPreviewReady ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 440),
            curve: Curves.easeOutCubic,
            child: Stack(
              fit: StackFit.expand,
              children: [
                localPreview,
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x55061026), Color(0x33061026), Color(0x99061026)],
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = widget.session.mediaMode == CallMediaMode.video;
    final cleanName = normalizeVolunteerDisplayName(widget.session.peerName);
    final avatarWidget = Container(
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppTokens.badgeIceTint.withValues(alpha: 0.16),
        border: Border.all(color: AppTokens.badgeIceTint.withValues(alpha: 0.45), width: 2),
      ),
      child: CommensysAvatar(
        avatarData: widget.session.peerAvatarData,
        identityKey: widget.session.peerUserId,
        avatarColorHex: widget.session.peerAvatarColor,
        size: 96,
        borderWidth: 2.5,
        borderColor: Colors.white,
      ),
    );

    return Material(
      key: const Key('incoming_call_overlay'),
      color: isVideo ? Colors.transparent : AppTokens.navyCanvasTop,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(child: _buildBackdropLayer(isVideo)),
          SafeArea(
            child: Column(
              children: [
                const Spacer(flex: 2),
                isVideo
                    ? avatarWidget
                    : ScaleTransition(
                        scale: Tween<double>(begin: 1.0, end: 1.07).animate(
                          CurvedAnimation(parent: _pulse, curve: Curves.easeInOut),
                        ),
                        child: avatarWidget,
                      ),
                const SizedBox(height: 18),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    cleanName,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: 'Arial',
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  isVideo ? 'Video Call' : 'Voice Call',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFamily: 'Arial',
                    color: Color(0xFFCBD5E1),
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Text(
                    widget.session.eventTitle,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Arial',
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const Spacer(flex: 2),
                Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: IncomingCallSwipeHandle(
                    isVideo: isVideo,
                    onAccept: widget.onAccept,
                    onDecline: widget.onDecline,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
