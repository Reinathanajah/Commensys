import 'dart:ui';

import 'package:flutter/material.dart';

/// Full-screen semi-blurred confirmation modal for permanent account deletion with plain Yes / No actions.
Future<bool> showDeleteAccountBlurConfirmDialog(
  BuildContext context, {
  required Future<String?> Function() onConfirmDelete,
}) async {
  final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  final res = await showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Konfirmasi Penghapusan Akun',
    barrierColor: Colors.transparent,
    transitionDuration: reducedMotion ? Duration.zero : const Duration(milliseconds: 200),
    pageBuilder: (dialogCtx, _, __) => _DeleteBlurConfirmBody(onConfirmDelete: onConfirmDelete),
    transitionBuilder: (ctx, anim, _, child) => FadeTransition(opacity: anim, child: child),
  );
  return res == true;
}

class _DeleteBlurConfirmBody extends StatefulWidget {
  final Future<String?> Function() onConfirmDelete;

  const _DeleteBlurConfirmBody({required this.onConfirmDelete});

  @override
  State<_DeleteBlurConfirmBody> createState() => _DeleteBlurConfirmBodyState();
}

class _DeleteBlurConfirmBodyState extends State<_DeleteBlurConfirmBody> {
  bool _busy = false;
  String? _error;

  Future<void> _submitDelete() async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    final err = await widget.onConfirmDelete();
    if (!mounted) return;
    if (err == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() { _busy = false; _error = err; });
    }
  }

  static ButtonStyle _plainStyle(Color fg) => TextButton.styleFrom(
    foregroundColor: fg,
    backgroundColor: Colors.transparent,
    minimumSize: const Size(64, 44),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
  );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: Semantics(
        namesRoute: true,
        label: 'Konfirmasi Penghapusan Akun',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _busy ? null : () => Navigator.of(context).pop(false),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 7, sigmaY: 7),
            child: Container(
              color: const Color(0xE0F4F8FF),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
              child: GestureDetector(
                onTap: () {},
                child: Material(
                  type: MaterialType.transparency,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text.rich(
                          TextSpan(
                            style: TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 16, fontWeight: FontWeight.w400, height: 1.45),
                            children: [
                              TextSpan(text: 'Benarkah anda ingin melakukan '),
                              TextSpan(text: 'Penghapusan Akun', style: TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w700)),
                            ],
                          ),
                          textAlign: TextAlign.center,
                        ),
                        if (_error != null && _error!.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFB91C1C), fontSize: 12.5, fontWeight: FontWeight.w400),
                          ),
                        ],
                        const SizedBox(height: 18),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            TextButton(
                              key: const Key('delete_confirm_yes'),
                              onPressed: _busy ? null : _submitDelete,
                              style: _plainStyle(const Color(0xFFB91C1C)),
                              child: Text(
                                _busy ? 'Menghapus...' : 'Yes',
                                style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFB91C1C), fontSize: 15.5, fontWeight: FontWeight.w400),
                              ),
                            ),
                            const SizedBox(width: 28),
                            TextButton(
                              key: const Key('delete_confirm_no'),
                              autofocus: true,
                              onPressed: _busy ? null : () => Navigator.of(context).pop(false),
                              style: _plainStyle(Colors.black),
                              child: const Text(
                                'No',
                                style: TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 15.5, fontWeight: FontWeight.w400),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
