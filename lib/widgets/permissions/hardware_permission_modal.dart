import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../theme/app_tokens.dart';
import 'permission_rationale_header.dart';

/// Explicit preflight/denial permission dialog for Commensys hardware access.
class HardwarePermissionDialog extends StatelessWidget {
  final HardwareKind kind;
  final String? detailMessage;
  final VoidCallback? onOpenSettings;

  const HardwarePermissionDialog({
    super.key,
    required this.kind,
    this.detailMessage,
    this.onOpenSettings,
  });

  static Future<bool> show(
    BuildContext context, {
    required HardwareKind kind,
    String? detailMessage,
    VoidCallback? onOpenSettings,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => HardwarePermissionDialog(
        kind: kind,
        detailMessage: detailMessage,
        onOpenSettings: onOpenSettings,
      ),
    );
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final isMic = kind == HardwareKind.microphone;
    final defaultBody = isMic
        ? 'Commensys membutuhkan akses mikrofon perangkat Anda untuk merekam catatan suara darurat secara nyata.'
        : 'Commensys membutuhkan akses kamera perangkat Anda untuk mengambil foto kejadian di lapangan.';

    return Dialog(
      backgroundColor: AppTokens.bgSurface,
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTokens.radiusModal),
        side: const BorderSide(color: AppTokens.borderCard, width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PermissionRationaleHeader(kind: kind),
            const SizedBox(height: 12),
            Text(
              (detailMessage != null && detailMessage!.trim().isNotEmpty)
                  ? detailMessage!
                  : defaultBody,
              style: const TextStyle(color: AppTokens.inkSecondary, fontSize: 13, height: 1.45),
            ),
            const SizedBox(height: 18),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text(
                    'Batal',
                    style: TextStyle(color: AppTokens.inkSecondary, fontWeight: FontWeight.w600),
                  ),
                ),
                OutlinedButton(
                  onPressed: () {
                    (onOpenSettings ?? () => Geolocator.openAppSettings()).call();
                    Navigator.of(context).pop(false);
                  },
                  style: OutlinedButton.styleFrom(side: const BorderSide(color: AppTokens.borderMedium)),
                  child: const Text('Pengaturan'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTokens.actionPrimary,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Izinkan & Coba Lagi'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
