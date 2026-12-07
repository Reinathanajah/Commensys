import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../services/app_error_logger.dart';
import '../../../services/media/avatar_crop_processor.dart';
import '../../../services/media/media_capture_types.dart';
import '../profile_motion.dart';
import 'crop_geometry_helper.dart';
import 'crop_stage_overlay.dart';
import 'photo_crop_dialog_chrome.dart';

Future<String?> showProfilePhotoCropDialog(
  BuildContext context, {
  required Uint8List imageBytes,
  String? mimeType,
}) => showProfileGenieDialog<String>(
  context,
  barrierLabel: 'Sesuaikan Foto',
  builder: (_) => ProfilePhotoCropDialog(imageBytes: imageBytes, lockSquare: true, maxOutputPx: 512, maxBytes: 1100000, confirmLabel: 'Gunakan', returnDataUri: true),
);

Future<CapturedPhoto?> showPhotoCropDialog(
  BuildContext context, {
  required Uint8List imageBytes,
  String? mimeType,
  bool lockSquare = false,
  int maxOutputPx = 1280,
  int maxBytes = 2400000,
  String confirmLabel = 'Done',
  String sourcePath = 'cropped_photo.png',
  String? sourceFileName,
}) => showProfileGenieDialog<CapturedPhoto>(
  context,
  barrierLabel: 'Sesuaikan Foto',
  builder: (_) => ProfilePhotoCropDialog(
    imageBytes: imageBytes, lockSquare: lockSquare, maxOutputPx: maxOutputPx,
    maxBytes: maxBytes, confirmLabel: confirmLabel, sourcePath: sourcePath, sourceFileName: sourceFileName, returnDataUri: false,
  ),
);

class ProfilePhotoCropDialog extends StatefulWidget {
  final Uint8List imageBytes;
  final bool lockSquare, returnDataUri;
  final int maxOutputPx, maxBytes;
  final String confirmLabel, sourcePath;
  final String? sourceFileName;

  const ProfilePhotoCropDialog({
    super.key,
    required this.imageBytes,
    this.lockSquare = true,
    this.maxOutputPx = 512,
    this.maxBytes = 1100000,
    this.confirmLabel = 'Gunakan',
    this.sourcePath = 'cropped_photo.png',
    this.sourceFileName,
    this.returnDataUri = true,
  });

  @override
  State<ProfilePhotoCropDialog> createState() => _ProfilePhotoCropDialogState();
}

class _ProfilePhotoCropDialogState extends State<ProfilePhotoCropDialog> {
  CropImageDimensions? _dims;
  Rect _cropRect = const Rect.fromLTWH(0, 0, 1, 1);
  int _quarterTurns = 0;
  int _spinEpoch = 0;
  bool _processing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    decodeImageDimensions(widget.imageBytes).then((dims) {
      if (!mounted || dims == null) return;
      setState(() {
        _dims = dims;
        _cropRect = defaultCropRectForStage(stageSize: _natSize(dims, _quarterTurns), lockSquare: widget.lockSquare);
      });
    });
  }

  Size _natSize(CropImageDimensions? d, int t) => d == null
      ? const Size(1, 1)
      : (t % 2 == 1 ? Size(d.height.toDouble(), d.width.toDouble()) : Size(d.width.toDouble(), d.height.toDouble()));

  void _setTurnsAndReset(int turns, {bool animateSpin = false}) {
    if (_processing) return;
    setState(() {
      _quarterTurns = turns;
      if (animateSpin) _spinEpoch += 1;
      _cropRect = defaultCropRectForStage(stageSize: _natSize(_dims, turns), lockSquare: widget.lockSquare);
    });
  }

  Future<void> _apply() async {
    if (_processing) return;
    setState(() { _processing = true; _error = null; });
    try {
      final res = await cropAndEncodePhoto(
        widget.imageBytes, normalizedCrop: _cropRect, quarterTurns: _quarterTurns,
        lockSquare: widget.lockSquare, maxOutputPx: widget.maxOutputPx, maxBytes: widget.maxBytes, sourcePath: widget.sourcePath, sourceFileName: widget.sourceFileName,
      );
      if (mounted) Navigator.of(context).pop(widget.returnDataUri ? buildAvatarDataUri(res.bytes, res.mimeType) : res);
    } on MediaCaptureException catch (e) {
      recordHandledError('PhotoCrop', e); if (mounted) setState(() => _error = '$e');
    } on Exception catch (e) {
      recordHandledError('PhotoCrop', e); if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.maybeOf(context), view = media?.size ?? const Size(400, 800), nat = _natSize(_dims, _quarterTurns);
    final disableAnim = media?.disableAnimations ?? false;
    final availW = math.max(120.0, math.min(440.0, view.width - 32.0));
    final availH = math.max(120.0, math.min(440.0, view.height * 0.56));
    final safeW = math.max(1.0, nat.width), safeH = math.max(1.0, nat.height);
    final scale = math.min(availW / safeW, availH / safeH);
    final stageW = math.max(24.0, safeW * scale), stageH = math.max(24.0, safeH * scale);

    return CropDialogStageFrame(
      maxWidth: 468,
      maxHeight: math.max(240.0, math.min(760.0, view.height * 0.92)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        CropDialogHeaderBar(
          processing: _processing,
          onReset: () => _setTurnsAndReset(0),
          onCancel: () => Navigator.of(context).pop(),
        ),
        const SizedBox(height: 6),
        Center(
          child: SizedBox(
            width: stageW,
            height: stageH,
            child: Stack(
              fit: StackFit.expand,
              children: [
                TweenAnimationBuilder<double>(
                  key: ValueKey(_spinEpoch),
                  tween: Tween<double>(begin: (_spinEpoch > 0 && !disableAnim) ? -math.pi / 2 : 0.0, end: 0.0),
                  duration: disableAnim ? Duration.zero : const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  builder: (_, angle, child) => Transform.rotate(angle: angle, child: child),
                  child: RotatedBox(
                    quarterTurns: _quarterTurns,
                    child: Image.memory(
                      widget.imageBytes,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_rounded, color: Colors.white, size: 40)),
                    ),
                  ),
                ),
                CropStageOverlay(
                  cropRect: _cropRect,
                  lockSquare: widget.lockSquare,
                  circularGuide: widget.lockSquare,
                  onCropChanged: (r) => setState(() => _cropRect = r),
                ),
              ],
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 6),
          Semantics(liveRegion: true, container: true, child: Text(_error!, style: const TextStyle(color: Color(0xFFFECACA), fontSize: 12), textAlign: TextAlign.center)),
        ],
        const SizedBox(height: 6),
        CropDialogActionBar(
          processing: _processing,
          disableAnimations: disableAnim,
          confirmLabel: widget.confirmLabel,
          onRotate: () => _setTurnsAndReset((_quarterTurns + 1) % 4, animateSpin: true),
          onApply: _apply,
        ),
      ]),
    );
  }
}
