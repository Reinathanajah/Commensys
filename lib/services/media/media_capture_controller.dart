import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../app_error_logger.dart';
import '../../widgets/permissions/hardware_permission_dialog.dart';
import 'crop_image_encoder.dart';
import 'camera_video_capture_helper.dart';
import 'media_capture_types.dart';
import 'media_mime_detector.dart';
import 'photo_filename_formatter.dart';
import 'photo_source_sheet.dart';
import 'web_camera/desktop_camera_bridge.dart';
import 'web_camera/web_camera_capture.dart';

class MediaCaptureService {
  static const int maxPhotoBytes = kMaxPhotoUploadBytes;

  final PhotoXFilePicker _picker;
  final VideoXFilePicker? _videoPicker;
  final bool _hasCustomPicker;

  MediaCaptureService({PhotoXFilePicker? picker, VideoXFilePicker? videoPicker})
      : _hasCustomPicker = picker != null || videoPicker != null,
        _picker = picker ?? _defaultPicker,
        _videoPicker = videoPicker;

  static Future<XFile?> _defaultPicker(ImageSource source) {
    return ImagePicker().pickImage(
      source: source,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 82,
    );
  }

  static String? detectImageMimeType(Uint8List bytes, {String? fileName}) =>
      detectCapturedImageMimeType(bytes, fileName: fileName);

  static MediaCaptureException classifyPlatformError(Object error) =>
      classifyMediaPlatformError(error);

  Future<CapturedPhoto?> _captureFromPickedXFile(XFile? file) async {
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      throw const MediaCaptureException(MediaCaptureFailureKind.emptyCapture, 'Berkas foto kosong dan tidak dapat dilampirkan.');
    }
    final rawName = file.name.trim().isNotEmpty ? file.name.trim() : file.path;
    if (bytes.lengthInBytes > maxPhotoBytes) {
      final normalized = await tryDownscaleOversizedImage(bytes, path: rawName, maxBytes: maxPhotoBytes);
      if (normalized != null) return normalized;
      throw const MediaCaptureException(MediaCaptureFailureKind.tooLarge, 'Ukuran foto melebihi batas maksimal 5 MB.');
    }
    final mime = detectCapturedImageMimeType(bytes, fileName: rawName);
    if (mime == null) {
      throw const MediaCaptureException(MediaCaptureFailureKind.unsupportedFormat, 'Format foto tidak didukung. Gunakan JPEG, PNG, atau WebP.');
    }
    return CapturedPhoto(
      path: file.path,
      fileName: resolvePhotoFileName(fileName: rawName, path: file.path, mimeType: mime),
      bytes: bytes,
      base64Data: base64Encode(bytes),
      mimeType: mime,
    );
  }

  Never _rethrowClassified(Object e, StackTrace st) {
    recordHandledError('media.capture_photo', e, st);
    throw classifyMediaPlatformError(e);
  }

  Future<CapturedPhoto?> capturePhoto({required ImageSource source}) async {
    XFile? file;
    try {
      file = await _picker(source);
    } on MediaCaptureException { rethrow; }
    on StateError catch (e, st) { _rethrowClassified(e, st); }
    on Exception catch (e, st) { _rethrowClassified(e, st); }
    return _captureFromPickedXFile(file);
  }

  Future<CapturedPhoto?> capturePhotoWithPermissionGate(
    BuildContext context, {
    required ImageSource source,
    bool allowVideo = false,
    bool preferVideo = false,
    VoidCallback? onOpenSettings,
  }) async {
    while (true) {
      try {
        if (!_hasCustomPicker && source == ImageSource.camera && kIsWeb && isWebCameraSupported) {
          return await openWebCameraCapture(context, allowVideo: allowVideo, preferVideo: preferVideo);
        }
        if (!_hasCustomPicker && source == ImageSource.camera && !kIsWeb && needsDesktopCameraDelegateBridge) {
          final bridged = await pickDesktopCameraBridge(context, _picker);
          return await _captureFromPickedXFile(bridged);
        }
        return await capturePhoto(source: source);
      } on MediaCaptureException catch (err) {
        if (err.kind != MediaCaptureFailureKind.permissionDenied || !context.mounted) {
          rethrow;
        }
        final retry = await HardwarePermissionDialog.show(
          context,
          kind: HardwareKind.camera,
          detailMessage: err.message,
          onOpenSettings: onOpenSettings,
        );
        if (!retry || !context.mounted) return null;
      }
    }
  }

  /// Camera-only sheet (used for Avatar crop or photo capture; zero gallery picking).
  Future<CapturedPhoto?> showPhotoSourceSheet(BuildContext context) {
    return capturePhotoWithPermissionGate(context, source: ImageSource.camera);
  }

  /// Hardware Camera photo/video intake (anti-fake-event: zero gallery picking).
  Future<CapturedPhoto?> captureMediaWithCamera(
    BuildContext context, {
    bool allowVideo = true,
    CapturedMediaKind? fixedMode,
    VoidCallback? onOpenSettings,
  }) async {
    if (!_hasCustomPicker && kIsWeb && isWebCameraSupported) {
      return capturePhotoWithPermissionGate(
        context,
        source: ImageSource.camera,
        allowVideo: allowVideo,
        preferVideo: fixedMode == CapturedMediaKind.video,
        onOpenSettings: onOpenSettings,
      );
    }
    final mode = fixedMode ?? (allowVideo ? await showCameraModeSelectionSheet(context, allowVideo: true) : CapturedMediaKind.photo);
    if (mode == null || !context.mounted) return null;
    if (mode == CapturedMediaKind.video) {
      return captureHardwareVideoWithGate(context, videoPicker: _videoPicker, onOpenSettings: onOpenSettings);
    }
    return capturePhotoWithPermissionGate(context, source: ImageSource.camera, onOpenSettings: onOpenSettings);
  }
}
