import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app_error_logger.dart';
import 'media_capture_types.dart';
import 'media_mime_detector.dart';
import 'photo_filename_formatter.dart';

class CropImageDimensions {
  final int width, height;
  const CropImageDimensions(this.width, this.height);
}

Future<CropImageDimensions?> decodeImageDimensions(Uint8List bytes) async {
  if (bytes.isEmpty || detectCapturedImageMimeType(bytes) == null) return null;
  ui.Codec? codec;
  ui.Image? img;
  try {
    codec = await ui.instantiateImageCodec(bytes);
    img = (await codec.getNextFrame()).image;
    return (img.width > 0 && img.height > 0) ? CropImageDimensions(img.width, img.height) : null;
  } on Exception catch (err) {
    ignoreExpectedCleanup('media.decode_dims', err);
    return null;
  } finally {
    img?.dispose();
    codec?.dispose();
  }
}

Future<CapturedPhoto?> tryDownscaleOversizedImage(
  Uint8List rawBytes, {
  String path = '',
  int maxBytes = 5 * 1024 * 1024,
  int maxSidePx = 1440,
}) async {
  if (rawBytes.lengthInBytes > 25 * 1024 * 1024 || detectCapturedImageMimeType(rawBytes) == null) return null;
  try {
    return await cropAndEncodePhoto(
      rawBytes,
      maxOutputPx: maxSidePx,
      maxBytes: maxBytes,
      sourcePath: path.isNotEmpty ? path : 'normalized_photo.png',
    );
  } on Exception catch (err, st) {
    recordHandledError('media.downscale_photo', err, st);
    return null;
  }
}

Future<ui.Image> _renderRotatedStage(ui.Image decoded, int turns) async {
  final srcW = decoded.width.toDouble();
  final srcH = decoded.height.toDouble();
  final odd = turns % 2 == 1;
  final natRotW = odd ? srcH : srcW;
  final natRotH = odd ? srcW : srcH;
  final stageScale = math.min(1.0, 1600.0 / math.max(natRotW, natRotH));
  final stageW = math.max(1, (natRotW * stageScale).round());
  final stageH = math.max(1, (natRotH * stageScale).round());
  final drawW = srcW * stageScale;
  final drawH = srcH * stageScale;
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec)
    ..translate(stageW / 2, stageH / 2)
    ..rotate(turns * (math.pi / 2));
  canvas.drawImageRect(
    decoded,
    Rect.fromLTWH(0, 0, srcW, srcH),
    Rect.fromLTWH(-drawW / 2, -drawH / 2, drawW, drawH),
    Paint()..filterQuality = FilterQuality.high,
  );
  final pic = rec.endRecording();
  try {
    return await pic.toImage(stageW, stageH);
  } finally {
    pic.dispose();
  }
}

Rect _resolveStageCropRect(double swD, double shD, Rect normalizedCrop, int turns, bool lockSquare) {
  final isFullUntouched = !lockSquare &&
      turns == 0 &&
      normalizedCrop.left <= 0.002 &&
      normalizedCrop.top <= 0.002 &&
      normalizedCrop.width >= 0.996 &&
      normalizedCrop.height >= 0.996;
  if (isFullUntouched) return Rect.fromLTWH(0, 0, swD, shD);
  final cropLeft = (normalizedCrop.left.clamp(0.0, 0.96) * swD).clamp(0.0, math.max(0.0, swD - 1.0)).toDouble();
  final cropTop = (normalizedCrop.top.clamp(0.0, 0.96) * shD).clamp(0.0, math.max(0.0, shD - 1.0)).toDouble();
  final maxAvailW = math.max(1.0, swD - cropLeft);
  final maxAvailH = math.max(1.0, shD - cropTop);
  final rawCropW = (normalizedCrop.width * swD).clamp(math.min(maxAvailW, 8.0), maxAvailW).toDouble();
  final rawCropH = (normalizedCrop.height * shD).clamp(math.min(maxAvailH, 8.0), maxAvailH).toDouble();
  return lockSquare ? _centeredSquare(cropLeft, cropTop, rawCropW, rawCropH) : Rect.fromLTWH(cropLeft, cropTop, rawCropW, rawCropH);
}

Future<Uint8List> _encodeCroppedPngBudget(
  ui.Image stageImage,
  Rect cropRect, {
  required bool lockSquare,
  required int maxOutputPx,
  required int maxBytes,
}) async {
  var scale = math.min(1.0, maxOutputPx / math.max(cropRect.width, cropRect.height));
  Uint8List? pngBytes;
  ui.Image? croppedImage;
  try {
    for (var i = 0; i < 4; i++) {
      final outW = lockSquare
          ? math.max(1, (math.min(cropRect.width, cropRect.height) * scale).round())
          : math.max(1, (cropRect.width * scale).round());
      final outH = lockSquare ? outW : math.max(1, (cropRect.height * scale).round());
      croppedImage?.dispose();
      final outRec = ui.PictureRecorder();
      Canvas(outRec).drawImageRect(
        stageImage,
        cropRect,
        Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
        Paint()..filterQuality = FilterQuality.high,
      );
      final outPic = outRec.endRecording();
      croppedImage = await outPic.toImage(outW, outH);
      outPic.dispose();
      final byteData = await croppedImage.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw const MediaCaptureException(MediaCaptureFailureKind.unsupportedFormat, 'Gagal mengekspor hasil crop.');
      }
      pngBytes = byteData.buffer.asUint8List();
      if (pngBytes.lengthInBytes <= maxBytes || math.max(outW, outH) <= 96) break;
      scale *= 0.72;
    }
  } finally {
    croppedImage?.dispose();
  }
  if (pngBytes == null || detectCapturedImageMimeType(pngBytes) != 'image/png') {
    throw const MediaCaptureException(MediaCaptureFailureKind.unsupportedFormat, 'Hasil ekspor foto gagal validasi keamanan.');
  }
  return pngBytes;
}

Future<CapturedPhoto> cropAndEncodePhoto(
  Uint8List sourceBytes, {
  Rect normalizedCrop = const Rect.fromLTWH(0, 0, 1, 1),
  int quarterTurns = 0,
  bool lockSquare = false,
  int maxOutputPx = 1280,
  int maxBytes = 2400000,
  String sourcePath = 'cropped_photo.png',
  String? sourceFileName,
}) async {
  if (sourceBytes.isEmpty) {
    throw const MediaCaptureException(MediaCaptureFailureKind.emptyCapture, 'Berkas foto kosong.');
  }
  if (detectCapturedImageMimeType(sourceBytes) == null) {
    throw const MediaCaptureException(MediaCaptureFailureKind.unsupportedFormat, 'Berkas foto tidak valid atau mengandung format terlarang.');
  }
  ui.Codec? codec;
  ui.Image? decoded;
  ui.Image? stageImage;
  try {
    codec = await ui.instantiateImageCodec(sourceBytes);
    decoded = (await codec.getNextFrame()).image;
    if (decoded.width < 1 || decoded.height < 1) {
      throw const MediaCaptureException(MediaCaptureFailureKind.unsupportedFormat, 'Dimensi foto tidak valid.');
    }
    final turns = ((quarterTurns % 4) + 4) % 4;
    stageImage = await _renderRotatedStage(decoded, turns);
    final cropRect = _resolveStageCropRect(stageImage.width.toDouble(), stageImage.height.toDouble(), normalizedCrop, turns, lockSquare);
    final pngBytes = await _encodeCroppedPngBudget(stageImage, cropRect, lockSquare: lockSquare, maxOutputPx: maxOutputPx, maxBytes: maxBytes);
    final resolvedName = syncPhotoExtensionForMime(resolvePhotoFileName(fileName: sourceFileName, path: sourcePath, mimeType: 'image/png'), 'image/png');
    return CapturedPhoto(path: sourcePath, fileName: resolvedName, bytes: pngBytes, base64Data: base64Encode(pngBytes), mimeType: 'image/png');
  } finally {
    decoded?.dispose();
    stageImage?.dispose();
    codec?.dispose();
  }
}

Rect _centeredSquare(double l, double t, double w, double h) {
  final s = math.min(w, h);
  return Rect.fromLTWH(l + (w - s) / 2, t + (h - s) / 2, s, s);
}
