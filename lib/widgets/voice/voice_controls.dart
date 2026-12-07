import 'package:flutter/material.dart';

class VoicePermissionNotice extends StatelessWidget {
  final String statusMessage;
  final bool permissionDenied;
  final VoidCallback onRetry, onOpenGuide;

  const VoicePermissionNotice({
    super.key,
    required this.statusMessage,
    required this.permissionDenied,
    required this.onRetry,
    required this.onOpenGuide,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        Text(statusMessage, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 12, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            TextButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh, size: 15, color: Color(0xFF10326E)),
              label: Text(
                permissionDenied ? 'Coba Izin Mikrofon Lagi' : 'Coba Rekam Lagi',
                style: const TextStyle(color: Color(0xFF10326E), fontSize: 11.5, fontWeight: FontWeight.w700),
              ),
            ),
            if (permissionDenied)
              OutlinedButton.icon(
                onPressed: onOpenGuide,
                style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF10326E), side: const BorderSide(color: Color(0xFF10326E))),
                icon: const Icon(Icons.info_outline, size: 15),
                label: const Text('Panduan Izin', style: TextStyle(fontSize: 11.5)),
              ),
          ],
        ),
      ],
    );
  }
}

class VoiceActionControls extends StatelessWidget {
  final bool isPaused, isSubmitting;
  final String submitTooltip;
  final VoidCallback onCancel, onTogglePause, onSubmit;

  const VoiceActionControls({
    super.key,
    required this.isPaused,
    required this.isSubmitting,
    this.submitTooltip = 'Kirim Catatan Suara',
    required this.onCancel,
    required this.onTogglePause,
    required this.onSubmit,
  });

  static ButtonStyle _plainIconStyle() => IconButton.styleFrom(
    backgroundColor: Colors.transparent,
    shadowColor: Colors.transparent,
    surfaceTintColor: Colors.transparent,
    shape: const CircleBorder(),
  );

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        IconButton(
          onPressed: isSubmitting ? null : onCancel,
          icon: const Icon(Icons.delete, color: Color(0xFFC81E1E)),
          iconSize: 28,
          tooltip: 'Batalkan & Hapus',
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          style: _plainIconStyle(),
        ),
        IconButton(
          onPressed: isSubmitting ? null : onTogglePause,
          icon: Icon(isPaused ? Icons.play_arrow : Icons.pause, color: Colors.black),
          iconSize: 32,
          tooltip: isPaused ? 'Lanjutkan Rekaman' : 'Jeda Rekaman',
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          style: _plainIconStyle(),
        ),
        IconButton(
          onPressed: isSubmitting ? null : onSubmit,
          icon: isSubmitting
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.black))
              : const Icon(Icons.send, color: Colors.black),
          iconSize: 26,
          tooltip: submitTooltip,
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          style: _plainIconStyle(),
        ),
      ],
    );
  }
}
