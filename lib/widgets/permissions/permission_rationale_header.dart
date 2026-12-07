import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';

enum HardwareKind { microphone, camera }

/// Header badge & title row for HardwarePermissionDialog.
class PermissionRationaleHeader extends StatelessWidget {
  final HardwareKind kind;

  const PermissionRationaleHeader({super.key, required this.kind});

  @override
  Widget build(BuildContext context) {
    final isMic = kind == HardwareKind.microphone;
    final title = isMic ? 'Izin Mikrofon Diperlukan' : 'Izin Kamera Diperlukan';
    final icon = isMic ? Icons.mic_none_rounded : Icons.photo_camera_outlined;

    return Row(
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: AppTokens.bgSubtle,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppTokens.borderCard),
          ),
          child: Icon(icon, color: AppTokens.actionPrimary, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              color: AppTokens.inkPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );
  }
}
