import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/app_error_logger.dart';
import '../../widgets/permissions/hardware_permission_dialog.dart';
import 'media_capture_types.dart';
import 'media_mime_detector.dart';
import 'photo_filename_formatter.dart';
import 'web_camera/desktop_camera_bridge.dart';

typedef VideoXFilePicker = Future<XFile?> Function({Duration? maxDuration});

Future<bool> _handleVideoPlatformFailure(
  BuildContext context,
  Object error,
  StackTrace st,
  VoidCallback? onOpenSettings,
) async {
  recordHandledError('media.capture_video', error, st);
  final typed = classifyMediaPlatformError(error);
  if (typed.kind == MediaCaptureFailureKind.permissionDenied && context.mounted) {
    final retry = await HardwarePermissionDialog.show(
      context, kind: HardwareKind.camera, detailMessage: typed.message, onOpenSettings: onOpenSettings,
    );
    return retry && context.mounted;
  }
  throw typed;
}

Future<XFile?> _pickRawHardwareVideo(BuildContext context, VideoXFilePicker? videoPicker) async {
  if (videoPicker != null) {
    return videoPicker(maxDuration: const Duration(seconds: 60));
  }
  if (!kIsWeb && needsDesktopCameraDelegateBridge) {
    if (!context.mounted) return null;
    return pickDesktopCameraBridge(context, (_) async => null, video: true);
  }
  return ImagePicker().pickVideo(source: ImageSource.camera, maxDuration: const Duration(seconds: 60));
}

Future<CapturedPhoto> _decodeAndValidateVideoFile(XFile picked) async {
  final bytes = await picked.readAsBytes();
  if (bytes.isEmpty) {
    throw const MediaCaptureException(MediaCaptureFailureKind.emptyCapture, 'File video kosong.');
  }
  if (bytes.length > kMaxVideoUploadBytes) {
    throw const MediaCaptureException(MediaCaptureFailureKind.tooLarge, 'Ukuran video maksimal 10 MB per upload.');
  }
  final mime = detectCapturedVideoMimeType(bytes, fileName: picked.name);
  if (mime == null) {
    throw const MediaCaptureException(MediaCaptureFailureKind.unsupportedFormat, 'Format video kamera harus MP4, WebM, MOV, atau 3GP.');
  }
  final name = resolvePhotoFileName(fileName: picked.name, path: picked.path, mimeType: mime);
  return CapturedPhoto(
    path: picked.path,
    fileName: name,
    bytes: bytes,
    base64Data: base64Encode(bytes),
    mimeType: mime,
    kind: CapturedMediaKind.video,
    trimStartSeconds: 0.0,
    trimEndSeconds: 10.0,
  );
}

/// Captures video strictly from hardware camera permissions and opens Kalceria Video Trimmer.
Future<CapturedPhoto?> captureHardwareVideoWithGate(
  BuildContext context, {
  VideoXFilePicker? videoPicker,
  VoidCallback? onOpenSettings,
}) async {
  XFile? picked;
  while (true) {
    if (!context.mounted) return null;
    try {
      picked = await _pickRawHardwareVideo(context, videoPicker);
      break;
    } on MediaCaptureException catch (e) {
      if (e.kind != MediaCaptureFailureKind.permissionDenied || !context.mounted) rethrow;
      final retry = await HardwarePermissionDialog.show(context, kind: HardwareKind.camera, detailMessage: e.message, onOpenSettings: onOpenSettings);
      if (!retry || !context.mounted) return null;
    } on StateError catch (e, st) {
      if (!context.mounted) return null;
      if (!await _handleVideoPlatformFailure(context, e, st, onOpenSettings)) return null;
    } on Exception catch (e, st) {
      if (!context.mounted) return null;
      if (!await _handleVideoPlatformFailure(context, e, st, onOpenSettings)) return null;
    }
  }
  if (picked == null) return null;
  return _decodeAndValidateVideoFile(picked);
}
