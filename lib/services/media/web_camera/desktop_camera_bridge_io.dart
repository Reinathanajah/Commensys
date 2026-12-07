import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import '../../../services/app_error_logger.dart';
import '../../../theme/app_tokens.dart';

bool get needsDesktopCameraDelegateBridge {
  if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) return false;
  final instance = ImagePickerPlatform.instance;
  return instance is CameraDelegatingImagePickerPlatform && instance.cameraDelegate == null;
}

List<Directory> _cameraCaptureDirs() {
  final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '';
  if (home.isEmpty) return const [];
  final sep = Platform.pathSeparator;
  return [
    Directory('$home${sep}Pictures${sep}Camera Roll'),
    Directory('$home${sep}OneDrive${sep}Pictures${sep}Camera Roll'),
    Directory('$home${sep}Videos${sep}Camera Roll'),
    Directory('$home${sep}Pictures${sep}Photo Booth Library${sep}Pictures'),
    Directory('$home${sep}Videos${sep}Webcam'),
  ];
}

Future<void> _launchSystemCameraApp() async {
  try {
    if (Platform.isWindows) {
      await Process.start('explorer.exe', ['microsoft.windows.camera:']);
    } else if (Platform.isMacOS) {
      await Process.start('open', ['-a', 'Photo Booth']);
    } else if (Platform.isLinux) {
      await Process.start('cheese', const []);
    }
  } on ProcessException catch (err, st) {
    recordHandledError('media.desktop_camera_launch', err, st);
  }
}

XFile? _findNewestCapturedFile({required DateTime since, required bool videoOnly}) {
  final allowedExts = videoOnly ? {'.mp4', '.mov', '.webm', '.m4v'} : {'.jpg', '.jpeg', '.png', '.webp'};
  File? newest;
  var newestMtime = since.subtract(const Duration(seconds: 2));
  for (final dir in _cameraCaptureDirs()) {
    if (!dir.existsSync()) continue;
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File) continue;
      final lower = entity.path.toLowerCase();
      if (!allowedExts.any(lower.endsWith)) continue;
      final mtime = entity.lastModifiedSync();
      if (mtime.isAfter(newestMtime)) {
        newestMtime = mtime;
        newest = entity;
      }
    }
  }
  return newest != null ? XFile(newest.path) : null;
}

/// Launches OS camera hardware app and accepts ONLY newly captured Camera Roll media (zero gallery browsing).
Future<XFile?> pickDesktopCameraBridge(
  BuildContext context,
  Future<XFile?> Function(ImageSource source) _, {
  bool video = false,
}) async {
  final launchedAt = DateTime.now();
  unawaited(_launchSystemCameraApp());
  if (!context.mounted) return null;
  final result = await showDialog<XFile?>(
    context: context,
    builder: (ctx) {
      String? missingNotice;
      return StatefulBuilder(
        builder: (innerCtx, setState) => AlertDialog(
          backgroundColor: AppTokens.bgSurface,
          title: const Text('Kamera Desktop', style: TextStyle(fontFamily: 'Arial', color: AppTokens.inkPrimary, fontSize: 16, fontWeight: FontWeight.w700)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                video
                    ? 'Kamera perangkat dibuka. Rekam video terlebih dahulu, lalu tekan Gunakan Hasil Kamera.'
                    : 'Kamera perangkat dibuka. Ambil foto terlebih dahulu, lalu tekan Gunakan Hasil Kamera.',
                style: const TextStyle(fontFamily: 'Arial', color: AppTokens.inkSecondary, fontSize: 13),
              ),
              if (missingNotice != null) ...[
                const SizedBox(height: 8),
                Text(missingNotice!, style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFB42318), fontSize: 12, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(null), child: const Text('Batal', style: TextStyle(fontFamily: 'Arial'))),
            FilledButton(
              onPressed: () {
                final picked = _findNewestCapturedFile(since: launchedAt, videoOnly: video);
                if (picked == null) {
                  setState(() => missingNotice = 'Belum ada hasil kamera baru yang tersimpan. Ambil dulu di aplikasi Kamera.');
                  return;
                }
                Navigator.of(ctx).pop(picked);
              },
              style: FilledButton.styleFrom(backgroundColor: AppTokens.royalBlueAccent, minimumSize: const Size(44, 44)),
              child: const Text('Gunakan Hasil Kamera', style: TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
    },
  );
  return result;
}
