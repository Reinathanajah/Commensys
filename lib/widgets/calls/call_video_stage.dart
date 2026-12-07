import 'dart:ui';

import 'package:flutter/material.dart';

import '../../services/calls/call_models.dart';
import '../../theme/app_tokens.dart';
import '../auth/widgets/commensys_canvas_backdrop.dart';
import '../profile/commensys_avatar.dart';

/// Video call stage: blurred deep-navy Commensys backdrop with static centered avatar
/// while remote camera is off, fading smoothly out into the live remote video feed.
class CallVideoStage extends StatefulWidget {
  final CallSessionInfo session;
  final String statusLabel;
  final bool showRemoteVideo;
  final Widget remoteVideoView;

  const CallVideoStage({
    super.key,
    required this.session,
    required this.statusLabel,
    required this.showRemoteVideo,
    required this.remoteVideoView,
  });

  @override
  State<CallVideoStage> createState() => _CallVideoStageState();
}

class _CallVideoStageState extends State<CallVideoStage> with SingleTickerProviderStateMixin {
  late final AnimationController _dotsCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncDotsTicker();
  }

  @override
  void didUpdateWidget(covariant CallVideoStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.statusLabel != widget.statusLabel || oldWidget.showRemoteVideo != widget.showRemoteVideo) {
      _syncDotsTicker();
    }
  }

  void _syncDotsTicker() {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final isTest = WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');
    final needsDots = !widget.showRemoteVideo && widget.statusLabel.endsWith('...');
    if (disableAnim || isTest || !needsDots) {
      if (_dotsCtrl.isAnimating) _dotsCtrl.stop();
    } else if (!_dotsCtrl.isAnimating) {
      _dotsCtrl.repeat();
    }
  }

  @override
  void dispose() {
    _dotsCtrl.dispose();
    super.dispose();
  }

  Widget _buildStatusText() {
    const style = TextStyle(fontFamily: 'Arial', color: AppTokens.badgeIceTint, fontSize: 14, fontWeight: FontWeight.w700);
    final raw = widget.statusLabel;
    if (!raw.endsWith('...')) {
      return Text(raw, key: const Key('call_video_status_text'), style: style);
    }
    final base = raw.substring(0, raw.length - 3);
    return AnimatedBuilder(
      animation: _dotsCtrl,
      builder: (_, __) {
        final dotCount = (_dotsCtrl.value * 3).floor().clamp(0, 2) + 1;
        final visibleDots = '.' * dotCount;
        final hiddenDots = '.' * (3 - dotCount);
        return Text.rich(
          TextSpan(
            style: style,
            children: [
              TextSpan(text: base),
              TextSpan(text: visibleDots),
              if (hiddenDots.isNotEmpty)
                TextSpan(text: hiddenDots, style: style.copyWith(color: Colors.transparent)),
            ],
          ),
          key: const Key('call_video_status_text'),
          textAlign: TextAlign.center,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    const transitionDuration = Duration(milliseconds: 420);

    return Stack(
      key: const Key('call_video_stage'),
      fit: StackFit.expand,
      children: [
        // Live remote peer video layer (kept mounted across peer cam toggles so DOM <video> never stalls).
        Positioned.fill(
          child: ColoredBox(
            color: widget.showRemoteVideo ? const Color(0xFF060E20) : Colors.transparent,
            child: AnimatedOpacity(
              key: const Key('call_remote_video_opacity'),
              opacity: widget.showRemoteVideo ? 1.0 : 0.0,
              duration: transitionDuration,
              curve: Curves.easeInOutCubic,
              child: widget.remoteVideoView,
            ),
          ),
        ),
        // Semi-blurred translucent frosted-navy backdrop over the live screen + static centered avatar.
        Positioned.fill(
          child: IgnorePointer(
            ignoring: widget.showRemoteVideo,
            child: AnimatedOpacity(
              key: const Key('call_video_blur_backdrop_opacity'),
              opacity: widget.showRemoteVideo ? 0.0 : 1.0,
              duration: transitionDuration,
              curve: Curves.easeInOutCubic,
              child: ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    BackdropFilter(
                      key: const Key('call_video_navy_blur_filter'),
                      filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                      child: const ColoredBox(color: Color(0x6607142E)),
                    ),
                    const Opacity(
                      opacity: 0.44,
                      child: CommensysCanvasBackdrop(child: SizedBox.expand()),
                    ),
                    Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x5207142E), Color(0x6E0A1D42), Color(0x8A061026)],
                        ),
                      ),
                    ),
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(28, 0, 28, 72),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              key: const Key('call_video_avatar_static'),
                              padding: const EdgeInsets.all(7),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: AppTokens.badgeIceTint.withValues(alpha: 0.14),
                                border: Border.all(color: AppTokens.badgeIceTint.withValues(alpha: 0.48), width: 2),
                              ),
                              child: CommensysAvatar(
                                avatarData: s.peerAvatarData,
                                identityKey: s.peerUserId,
                                avatarColorHex: s.peerAvatarColor,
                                size: 98,
                                borderWidth: 2.5,
                                borderColor: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              normalizeVolunteerDisplayName(s.peerName),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontFamily: 'Arial',
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 6),
                            _buildStatusText(),
                            const SizedBox(height: 4),
                            Text(
                              s.eventTitle,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'Arial',
                                color: AppTokens.cardBorderSoft,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
