import 'dart:async';

import 'package:flutter/material.dart';

import '../media_capture_types.dart';

abstract class VideoTrimPreviewHandle {
  Future<void> play();
  Future<void> pause();
  Future<void> seekTo(double seconds);
  Future<void> setMuted(bool muted);
  void dispose();
}

Future<CapturedPhoto?> openWebCameraCapture(
  BuildContext context, {
  bool allowVideo = true,
  bool preferVideo = false,
}) async => null;

bool get isWebCameraSupported => false;

Widget buildPlatformVideoTrimPreview({
  required CapturedPhoto item,
  required double trimStart,
  required double trimEnd,
  required ValueChanged<double> onDurationKnown,
  required ValueChanged<VideoTrimPreviewHandle> onHandleReady,
  ValueChanged<double>? onAspectKnown,
  ValueChanged<double>? onPositionChanged,
  ValueChanged<bool>? onPlayingChanged,
  bool autoPlay = false,
  bool controls = false,
}) => const SizedBox.shrink();
