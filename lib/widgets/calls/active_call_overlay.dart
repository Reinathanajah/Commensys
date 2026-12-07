import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../services/calls/call_active_session_controller.dart';
import '../../services/calls/call_models.dart';
import '../../services/calls/call_signaling_controller.dart';
import '../../theme/app_tokens.dart';
import '../auth/widgets/commensys_canvas_backdrop.dart';
import 'call_active_top_bar.dart';
import 'call_add_participant_sheet.dart';
import 'call_controls_bar.dart';
import 'call_group_stage.dart';
import 'call_video_stage.dart';
import 'call_voice_stage.dart';

class ActiveCallOverlay extends StatefulWidget {
  final CallSignalingController signaling;
  const ActiveCallOverlay({super.key, required this.signaling});

  @override
  State<ActiveCallOverlay> createState() => _ActiveCallOverlayState();
}

class _ActiveCallOverlayState extends State<ActiveCallOverlay> with TickerProviderStateMixin {
  late final CallActiveSessionController _activeCtrl = CallActiveSessionController(widget.signaling);
  late final AnimationController _controlsSlideCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );
  late final AnimationController _genieCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  late final bool _startedWithGenie =
      widget.signaling.acceptedFromVideoPreview && widget.signaling.activeCall?.mediaMode == CallMediaMode.video;

  @override
  void initState() {
    super.initState();
    widget.signaling.rtc.setLocalVideoBlur(0.0);
    _controlsSlideCtrl.forward();
    if (_startedWithGenie) {
      _genieCtrl.forward();
    } else {
      _genieCtrl.value = 1.0;
    }
  }

  @override
  void dispose() {
    _controlsSlideCtrl.dispose();
    _genieCtrl.dispose();
    _activeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controlsCurve = CurvedAnimation(parent: _controlsSlideCtrl, curve: Curves.easeOutCubic);
    final controlsOffset = Tween<Offset>(begin: const Offset(0, 1.35), end: Offset.zero).animate(controlsCurve);

    return ListenableBuilder(
      listenable: Listenable.merge([widget.signaling, _activeCtrl]),
      builder: (context, _) {
        final s = widget.signaling.activeCall;
        if (s == null) return const SizedBox.shrink();
        final phase = widget.signaling.phase;
        final isConnected = phase == CallPhase.active;
        final isVideoCall = s.mediaMode == CallMediaMode.video;
        final showRemoteVideo = isVideoCall && isConnected && _activeCtrl.isRemoteCamEnabled;
        final statusLabel = isConnected
            ? _activeCtrl.formattedDuration
            : (widget.signaling.statusMessage ?? (phase == CallPhase.ringingOut ? 'Memanggil...' : 'Menghubungkan...'));

        final isGroup = widget.signaling.isGroupCallView;
        final stage = isGroup
            ? CallGroupStage(
                members: widget.signaling.groupRoster,
                mediaMode: s.mediaMode,
                rtc: widget.signaling.rtc,
                isLocalCamEnabled: _activeCtrl.isCamEnabled,
                isLocalMuted: _activeCtrl.isMuted,
                onFlipCamera: _activeCtrl.flipCamera,
                flipCount: _activeCtrl.flipCount,
              )
            : (isVideoCall
                ? CallVideoStage(
                    session: s,
                    statusLabel: statusLabel,
                    showRemoteVideo: showRemoteVideo,
                    remoteVideoView: widget.signaling.rtc.buildRemoteVideoView(key: const Key('call_remote_video_view')),
                  )
                : CommensysCanvasBackdrop(
                    child: CallVoiceStage(session: s, statusLabel: statusLabel),
                  ));

        return Material(
          key: const Key('active_call_overlay'),
          color: isVideoCall && !isGroup ? Colors.transparent : AppTokens.navyCanvasTop,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final viewSize = Size(constraints.maxWidth, constraints.maxHeight);
              if (viewSize.height < 340 || viewSize.width < 280) {
                return _buildNativePipSurface(s: s, stage: stage, statusLabel: statusLabel, isVideoCall: isVideoCall);
              }
              final bottomInset = MediaQuery.paddingOf(context).bottom;
              return Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(child: stage),
                  if (isVideoCall && !isGroup) _buildAnimatedLocalPip(context, viewSize, bottomInset),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: CallActiveTopBar(
                      session: s,
                      isGroup: isGroup,
                      isVideoCall: isVideoCall,
                      participantCount: widget.signaling.groupRoster.length,
                      statusLabel: statusLabel,
                      canAddParticipants: widget.signaling.canAddParticipants,
                      onMinimize: widget.signaling.minimizeCall,
                      onAddParticipant: () => showCallAddParticipantSheet(context, widget.signaling),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 26),
                        child: Center(
                          child: SlideTransition(
                            key: const Key('call_controls_slide_up'),
                            position: controlsOffset,
                            child: FadeTransition(
                              opacity: controlsCurve,
                              child: CallControlsBar(
                                isVideoCall: isVideoCall,
                                canUpgradeToVideo: !isVideoCall && isConnected,
                                isMuted: _activeCtrl.isMuted,
                                isCamEnabled: _activeCtrl.isCamEnabled,
                                isSpeakerOn: _activeCtrl.isSpeakerOn,
                                onToggleMute: _activeCtrl.toggleMute,
                                onToggleCamera: _activeCtrl.toggleCamera,
                                onUpgradeToVideo: _activeCtrl.upgradeToVideo,
                                onToggleSpeaker: _activeCtrl.toggleSpeaker,
                                onEndCall: widget.signaling.endOrRejectCall,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildNativePipSurface({required CallSessionInfo s, required Widget stage, required String statusLabel, required bool isVideoCall}) {
    final label = normalizeVolunteerDisplayName(s.peerName);
    const navyGrad = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [AppTokens.navyCanvasTop, AppTokens.navyCanvasMid]);
    final scrimGrad = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black.withValues(alpha: isVideoCall ? 0.68 : 0.35)]);
    return Stack(
      key: const Key('native_pip_call_surface'),
      fit: StackFit.expand,
      children: [
        isVideoCall ? stage : Container(decoration: const BoxDecoration(gradient: navyGrad)),
        DecoratedBox(decoration: BoxDecoration(gradient: scrimGrad)),
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(isVideoCall ? Icons.videocam_rounded : Icons.call_rounded, color: Colors.white, size: 22),
                const SizedBox(height: 4),
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(statusLabel, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.badgeIceTint, fontSize: 11, fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()])),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAnimatedLocalPip(BuildContext context, Size viewSize, double bottomInset) {
    final screenW = viewSize.width;
    final screenH = viewSize.height;
    final pipW = screenW >= 600 ? 164.0 : (screenW * 0.31).clamp(116.0, 140.0);
    final pipH = screenW >= 600 ? 220.0 : (pipW * 1.38).roundToDouble();
    final targetLeft = math.max(0.0, screenW - pipW - 16.0);
    final targetTop = math.max(0.0, screenH - pipH - 108.0 - bottomInset);
    final visible = _activeCtrl.isCamEnabled;

    return AnimatedBuilder(
      animation: _genieCtrl,
      builder: (context, _) {
        final t = Curves.easeInOutCubic.transform(_genieCtrl.value);
        final left = lerpDouble(0.0, targetLeft, t)!;
        final top = lerpDouble(0.0, targetTop, t)!;
        final width = lerpDouble(screenW, pipW, t)!;
        final height = lerpDouble(screenH, pipH, t)!;
        final radius = lerpDouble(0.0, 18.0, t)!;
        // Subtle mid-flight Genie funnel taper toward bottom-right corner
        final pinch = math.sin(t * math.pi) * 0.08;
        final matrix = Matrix4.identity()
          ..setEntry(3, 2, 0.0012)
          ..rotateY(-pinch)
          ..rotateX(pinch * 0.7);

        return Positioned(
          key: const Key('call_local_pip_genie_motion'),
          left: left,
          top: top,
          width: width,
          height: height,
          child: IgnorePointer(
            ignoring: !visible,
            child: AnimatedOpacity(
              key: const Key('call_local_pip_opacity'),
              opacity: visible ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              child: AnimatedScale(
                scale: visible ? 1.0 : 0.86,
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
                child: Transform(
                  alignment: Alignment.bottomRight,
                  transform: matrix,
                  child: Container(
                    key: const Key('call_local_pip_container'),
                    width: width,
                    height: height,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: const Color(0xFF0A1938),
                      borderRadius: BorderRadius.circular(radius),
                      boxShadow: t > 0.25
                          ? const [BoxShadow(color: Color(0x66061026), blurRadius: 16, offset: Offset(0, 8))]
                          : const [],
                    ),
                    // Keep local HtmlElementView mounted across camera toggles so browser <video> never detaches/stalls on 2nd toggle.
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        widget.signaling.rtc.buildLocalVideoView(key: const Key('call_local_video_view')),
                        if (visible && t > 0.75)
                          Positioned(
                            right: 4,
                            bottom: 4,
                            child: Tooltip(
                              message: 'Balik Kamera',
                              child: Semantics(
                                button: true,
                                label: 'Balik Kamera',
                                child: GestureDetector(
                                  key: const Key('call_local_pip_flip_btn'),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: _activeCtrl.flipCamera,
                                  child: SizedBox(
                                    width: 44,
                                    height: 44,
                                    child: Center(
                                      child: Container(
                                        width: 38,
                                        height: 38,
                                        decoration: const BoxDecoration(
                                          color: Color(0xA607142E),
                                          shape: BoxShape.circle,
                                        ),
                                        child: AnimatedRotation(
                                          key: const Key('call_local_pip_flip_rotation'),
                                          turns: _activeCtrl.flipCount.toDouble(),
                                          duration: const Duration(milliseconds: 480),
                                          curve: Curves.easeInOutCubic,
                                          child: const Icon(Icons.sync_rounded, color: Colors.white, size: 21),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
