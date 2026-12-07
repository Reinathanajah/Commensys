import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../services/media/media_capture_types.dart';
import '../../services/media/web_camera/web_camera_capture.dart';
import 'evidence_lightbox_frame.dart';
import 'evidence_video_control_bar.dart';

/// Appends bearer JWT as query param only for backend `/api/media/` streaming on HTML5 `<video>`.
String resolveAuthorizedVideoUrl(String rawUrl, String? authorizationHeader) {
  final cleanAuth = (authorizationHeader ?? '').trim();
  if (!cleanAuth.startsWith('Bearer ') || rawUrl.startsWith('blob:') || rawUrl.startsWith('data:')) return rawUrl;
  final token = cleanAuth.substring(7).trim();
  if (token.isEmpty) return rawUrl;
  final uri = Uri.tryParse(rawUrl);
  if (uri == null || uri.queryParameters.containsKey('token')) return rawUrl;
  return uri.replace(queryParameters: {...uri.queryParameters, 'token': token}).toString();
}

double _parseDurationSeconds(String? label, double? fallback) {
  if (fallback != null && fallback.isFinite && fallback > 0) return fallback;
  if (label == null || !label.contains(':')) return 10.0;
  final parts = label.split(':');
  final m = int.tryParse(parts[0].trim()) ?? 0, s = int.tryParse(parts[1].trim()) ?? 0;
  final total = (m * 60 + s).toDouble();
  return total > 0 ? total : 10.0;
}

Future<void> showEvidenceVideoModal(
  BuildContext context, {
  required String videoUrl,
  required String title,
  String? durationLabel,
  String? authorizationHeader,
  CapturedPhoto? capturedVideo,
  Duration controlsDimDelay = const Duration(milliseconds: 2200),
}) {
  final authedUrl = resolveAuthorizedVideoUrl(videoUrl, authorizationHeader);
  return showFramelessMediaLightbox(
    context,
    barrierLabel: title.trim().isEmpty ? 'Putar Video' : title,
    closeButtonKey: const Key('evidence_video_close_btn'),
    contentBuilder: (_, maxW, maxH) => _NaturalEvidenceVideoView(
      videoUrl: authedUrl,
      durationLabel: durationLabel,
      capturedVideo: capturedVideo,
      controlsDimDelay: controlsDimDelay,
      maxWidth: maxW,
      maxHeight: maxH,
    ),
  );
}

class _NaturalEvidenceVideoView extends StatefulWidget {
  final String videoUrl;
  final String? durationLabel;
  final CapturedPhoto? capturedVideo;
  final Duration controlsDimDelay;
  final double maxWidth, maxHeight;

  const _NaturalEvidenceVideoView({
    required this.videoUrl,
    this.durationLabel,
    this.capturedVideo,
    required this.controlsDimDelay,
    required this.maxWidth,
    required this.maxHeight,
  });

  @override
  State<_NaturalEvidenceVideoView> createState() => _NaturalEvidenceVideoViewState();
}

class _NaturalEvidenceVideoViewState extends State<_NaturalEvidenceVideoView> {
  double _aspectRatio = 16 / 9, _posSec = 0.0;
  late double _durSec;
  bool _playing = kIsWeb;
  bool _muted = false;
  bool _controlsBright = true;
  VideoTrimPreviewHandle? _player;
  Timer? _simTimer;
  Timer? _dimTimer;

  @override
  void initState() {
    super.initState();
    _durSec = _parseDurationSeconds(widget.durationLabel, widget.capturedVideo?.durationSeconds);
    if (_playing) _armAutoDimTimer();
  }

  @override
  void dispose() {
    _simTimer?.cancel();
    _dimTimer?.cancel();
    _player?.dispose();
    super.dispose();
  }

  void _armAutoDimTimer() {
    _dimTimer?.cancel();
    if (!_playing) return;
    _dimTimer = Timer(widget.controlsDimDelay, () {
      if (mounted && _playing) setState(() => _controlsBright = false);
    });
  }

  void _wakeControls() {
    if (!_controlsBright) setState(() => _controlsBright = true);
    _armAutoDimTimer();
  }

  void _togglePlayPause() {
    if (_player != null) {
      final next = !_playing;
      if (next) {
        unawaited(_player!.play());
      } else {
        unawaited(_player!.pause());
      }
      setState(() {
        _playing = next;
        _controlsBright = true;
      });
      if (next) {
        _armAutoDimTimer();
      } else {
        _dimTimer?.cancel();
      }
      return;
    }
    final next = !_playing;
    _simTimer?.cancel();
    setState(() {
      _playing = next;
      _controlsBright = true;
      if (next && _posSec >= _durSec) _posSec = 0.0;
    });
    if (next) {
      _armAutoDimTimer();
      _simTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (!mounted || !_playing) {
          _simTimer?.cancel();
          return;
        }
        setState(() {
          _posSec += 0.1;
          if (_posSec >= _durSec) {
            _posSec = _durSec;
            _playing = false;
            _controlsBright = true;
            _dimTimer?.cancel();
            _simTimer?.cancel();
          }
        });
      });
    } else {
      _dimTimer?.cancel();
    }
  }

  void _toggleMute() {
    final next = !_muted;
    setState(() => _muted = next);
    unawaited(_player?.setMuted(next));
    _wakeControls();
  }

  void _seekTo(double seconds) {
    final target = seconds.clamp(0.0, _durSec);
    unawaited(_player?.seekTo(target));
    setState(() => _posSec = target);
    _wakeControls();
  }

  @override
  Widget build(BuildContext context) {
    final maxVideoH = (widget.maxHeight - 52.0).clamp(120.0, widget.maxHeight);
    final boxW = (maxVideoH * _aspectRatio <= widget.maxWidth) ? (maxVideoH * _aspectRatio) : widget.maxWidth;
    final boxH = boxW / _aspectRatio;
    final previewItem = widget.capturedVideo ??
        CapturedPhoto(
          path: widget.videoUrl,
          bytes: Uint8List(0),
          base64Data: '',
          mimeType: 'video/mp4',
          kind: CapturedMediaKind.video,
          durationSeconds: _durSec,
        );

    return SizedBox(
      width: boxW,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: boxW,
            height: boxH,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                color: Colors.black,
                alignment: Alignment.center,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (kIsWeb)
                      buildPlatformVideoTrimPreview(
                        item: previewItem,
                        trimStart: 0,
                        trimEnd: 1,
                        controls: false,
                        autoPlay: true,
                        onDurationKnown: (d) {
                          if (mounted && d > 0) setState(() => _durSec = d);
                        },
                        onAspectKnown: (ar) {
                          if (mounted && ar > 0.25 && ar < 3.5) setState(() => _aspectRatio = ar);
                        },
                        onPositionChanged: (t) {
                          if (mounted && t.isFinite) setState(() => _posSec = t.clamp(0.0, _durSec));
                        },
                        onPlayingChanged: (p) {
                          if (!mounted) return;
                          setState(() {
                            _playing = p;
                            if (!p) _controlsBright = true;
                          });
                          if (p) {
                            _armAutoDimTimer();
                          } else {
                            _dimTimer?.cancel();
                          }
                        },
                        onHandleReady: (h) {
                          if (!mounted) return;
                          _player = h;
                          unawaited(h.setMuted(_muted));
                        },
                      )
                    else
                      const SizedBox.expand(),
                    // Full-video tap receiver waking the center Play/Pause button
                    Positioned.fill(
                      child: GestureDetector(
                        key: const Key('evidence_video_surface_tap'),
                        behavior: HitTestBehavior.translucent,
                        onTap: _wakeControls,
                        child: Center(
                          child: AnimatedOpacity(
                            key: const Key('evidence_video_center_btn_opacity'),
                            opacity: _controlsBright ? 1.0 : 0.16,
                            duration: const Duration(milliseconds: 280),
                            curve: Curves.easeOutCubic,
                            child: Semantics(
                              button: true,
                              label: _playing ? 'Jeda video' : 'Putar video',
                              child: Material(
                                color: const Color(0x73000000),
                                shape: const CircleBorder(),
                                child: InkWell(
                                  key: const Key('evidence_video_play_pause_btn'),
                                  onTap: _togglePlayPause,
                                  customBorder: const CircleBorder(),
                                  child: SizedBox(
                                    width: 60,
                                    height: 60,
                                    child: Center(
                                      child: Icon(
                                        _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                        color: Colors.white,
                                        size: 34,
                                      ),
                                    ),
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
          const SizedBox(height: 6),
          EvidenceVideoControlBar(
            positionSeconds: _posSec,
            durationSeconds: _durSec,
            isMuted: _muted,
            onSeekToSeconds: _seekTo,
            onToggleMute: _toggleMute,
          ),
        ],
      ),
    );
  }
}
