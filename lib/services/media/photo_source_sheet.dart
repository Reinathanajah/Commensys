import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';
import 'media_capture_types.dart';

/// Camera-only capture mode selector for native OS camera intents (ZERO gallery selection).
Future<CapturedMediaKind?> showCameraModeSelectionSheet(
  BuildContext context, {
  bool allowVideo = true,
}) {
  if (!allowVideo) return Future.value(CapturedMediaKind.photo);
  final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  return showModalBottomSheet<CapturedMediaKind>(
    context: context,
    backgroundColor: AppTokens.bgSurface,
    sheetAnimationStyle: AnimationStyle(
      duration: disableAnim ? Duration.zero : const Duration(milliseconds: 240),
      reverseDuration: disableAnim ? Duration.zero : const Duration(milliseconds: 200),
    ),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      side: BorderSide(color: AppTokens.borderCard, width: 1.0),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.topRight,
              child: IconButton(
                key: const Key('photo_source_close_btn'),
                onPressed: () => Navigator.of(ctx).pop(),
                tooltip: 'Tutup',
                constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                icon: const Icon(Icons.close_rounded, color: Colors.black, size: 22),
              ),
            ),
            _cameraModeRow(
              rowKey: const Key('photo_source_camera_btn'),
              icon: Icons.photo_camera_rounded,
              label: 'Ambil Foto',
              onTap: () => Navigator.of(ctx).pop(CapturedMediaKind.photo),
            ),
            const SizedBox(height: 6),
            _cameraModeRow(
              rowKey: const Key('camera_mode_video_btn'),
              icon: Icons.videocam_rounded,
              label: 'Rekam Video',
              onTap: () => Navigator.of(ctx).pop(CapturedMediaKind.video),
            ),
          ],
        ),
      ),
    ),
  );
}

Widget _cameraModeRow({
  required Key rowKey,
  required IconData icon,
  required String label,
  required VoidCallback onTap,
}) {
  return Material(
    color: Colors.transparent,
    borderRadius: BorderRadius.circular(12),
    child: InkWell(
      key: rowKey,
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Row(
          children: [
            Icon(icon, color: AppTokens.navyCanvasMid, size: 22),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(fontFamily: 'Arial', color: AppTokens.inkPrimary, fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
