import 'package:flutter/material.dart';

class CropDialogHeaderBar extends StatelessWidget {
  final bool processing;
  final VoidCallback onReset;
  final VoidCallback onCancel;

  const CropDialogHeaderBar({
    super.key,
    required this.processing,
    required this.onReset,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Expanded(
          child: Text(
            'Sesuaikan Foto',
            style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ),
        IconButton(
          key: const Key('avatar_crop_reset_btn'),
          onPressed: processing ? null : onReset,
          tooltip: 'Reset',
          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          icon: const Icon(Icons.undo_rounded, color: Colors.white, size: 22),
        ),
        IconButton(
          key: const Key('avatar_crop_cancel_btn'),
          onPressed: processing ? null : onCancel,
          tooltip: 'Batal',
          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          icon: const Icon(Icons.close_rounded, color: Colors.white, size: 24),
        ),
      ],
    );
  }
}

class CropDialogActionBar extends StatelessWidget {
  final bool processing, disableAnimations;
  final String confirmLabel;
  final VoidCallback onRotate, onApply;

  const CropDialogActionBar({
    super.key,
    required this.processing,
    required this.disableAnimations,
    required this.confirmLabel,
    required this.onRotate,
    required this.onApply,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const SizedBox(width: 44),
        IconButton(
          key: const Key('avatar_crop_rotate_btn'),
          onPressed: processing ? null : onRotate,
          tooltip: 'Rotate 90°',
          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          icon: const Icon(Icons.rotate_right_rounded, color: Colors.white, size: 24),
        ),
        IconButton(
          key: const Key('avatar_crop_apply_btn'),
          onPressed: processing ? null : onApply,
          tooltip: confirmLabel,
          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          icon: processing
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: const Color(0xFF3B82F6),
                    value: disableAnimations ? 0.6 : null,
                  ),
                )
              : const Icon(Icons.send_rounded, color: Color(0xFF3B82F6), size: 26),
        ),
      ],
    );
  }
}

class CropDialogStageFrame extends StatelessWidget {
  final double maxWidth, maxHeight;
  final Widget child;

  const CropDialogStageFrame({super.key, required this.maxWidth, required this.maxHeight, required this.child});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
        child: Material(
          color: Colors.transparent,
          elevation: 0,
          child: SingleChildScrollView(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), child: child),
        ),
      ),
    );
  }
}
