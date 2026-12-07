import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

const int kMaxIncidentMediaFiles = 5;
const int kMaxIncidentMediaTotalBytes = 10 * 1024 * 1024;
const int kMaxPhotoUploadBytes = 5 * 1024 * 1024;
const int kMaxVideoUploadBytes = 10 * 1024 * 1024;

enum CapturedMediaKind { photo, video }

enum MediaCaptureFailureKind {
  permissionDenied,
  deviceNotFound,
  hardwareBusy,
  emptyCapture,
  tooLarge,
  unsupportedFormat,
}

class MediaCaptureException implements Exception {
  final MediaCaptureFailureKind kind;
  final String message;

  const MediaCaptureException(this.kind, this.message);

  @override
  String toString() => message;
}

class CapturedPhoto {
  final String path;
  final String? fileName;
  final Uint8List bytes;
  final String base64Data;
  final String mimeType;
  final CapturedMediaKind kind;
  final double? durationSeconds;
  final double? trimStartSeconds;
  final double? trimEndSeconds;
  final int rotationDegrees;
  final Uint8List? thumbnailBytes;

  const CapturedPhoto({
    required this.path,
    this.fileName,
    required this.bytes,
    required this.base64Data,
    required this.mimeType,
    this.kind = CapturedMediaKind.photo,
    this.durationSeconds,
    this.trimStartSeconds,
    this.trimEndSeconds,
    this.rotationDegrees = 0,
    this.thumbnailBytes,
  });

  bool get isVideo => kind == CapturedMediaKind.video || mimeType.toLowerCase().startsWith('video/');
  int get sizeBytes => bytes.lengthInBytes;

  CapturedPhoto copyWith({
    String? path,
    String? fileName,
    Uint8List? bytes,
    String? base64Data,
    String? mimeType,
    CapturedMediaKind? kind,
    double? durationSeconds,
    double? trimStartSeconds,
    double? trimEndSeconds,
    int? rotationDegrees,
    Uint8List? thumbnailBytes,
  }) => CapturedPhoto(
    path: path ?? this.path,
    fileName: fileName ?? this.fileName,
    bytes: bytes ?? this.bytes,
    base64Data: base64Data ?? this.base64Data,
    mimeType: mimeType ?? this.mimeType,
    kind: kind ?? this.kind,
    durationSeconds: durationSeconds ?? this.durationSeconds,
    trimStartSeconds: trimStartSeconds ?? this.trimStartSeconds,
    trimEndSeconds: trimEndSeconds ?? this.trimEndSeconds,
    rotationDegrees: rotationDegrees ?? this.rotationDegrees,
    thumbnailBytes: thumbnailBytes ?? this.thumbnailBytes,
  );
}

typedef PhotoXFilePicker = Future<XFile?> Function(ImageSource source);
