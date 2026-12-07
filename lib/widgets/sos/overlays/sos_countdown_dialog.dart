import 'dart:async';
import 'package:flutter/material.dart';
import '../../shell/domino_wave_text.dart';
import '../../shell/liquid_glass.dart';

class SosCountdownDialog extends StatefulWidget {
  final VoidCallback onConfirmed;
  final VoidCallback onCanceled;
  final String title;

  const SosCountdownDialog({
    super.key,
    required this.onConfirmed,
    required this.onCanceled,
    this.title = 'MEMPERSIAPKAN SIARAN DARURAT',
  });

  @override
  State<SosCountdownDialog> createState() => _SosCountdownDialogState();
}

class _SosCountdownDialogState extends State<SosCountdownDialog>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  int _secondsLeft = 3;
  bool _settled = false;
  Timer? _timer;
  late final AnimationController _crossfadeController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _crossfadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000),
    )..forward();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_settled) {
        timer.cancel();
        return;
      }
      if (_secondsLeft <= 1) {
        _settled = true;
        timer.cancel();
        widget.onConfirmed();
      } else {
        setState(() => _secondsLeft -= 1);
      }
    });
  }

  void _cancelCountdown() {
    if (_settled) return;
    _settled = true;
    _timer?.cancel();
    widget.onCanceled();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _cancelCountdown();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settled = true;
    _timer?.cancel();
    _crossfadeController.dispose();
    super.dispose();
  }

  Widget _logoAsset(String asset, IconData icon, Color fallbackColor) {
    return Image.asset(
      asset,
      width: 130,
      height: 130,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => Icon(icon, size: 90, color: fallbackColor),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24),
      elevation: 0,
      child: LiquidGlassBox(
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 24),
        borderRadius: BorderRadius.circular(28),
        blur: 12.0,
        color: const Color(0xFF0A101C).withValues(alpha: 0.72),
        border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DominoWaveText(
              text: widget.title,
              style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w900, letterSpacing: 2.0),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: 140,
              height: 140,
              child: AnimatedBuilder(
                animation: _crossfadeController,
                builder: (_, __) {
                  final p = _crossfadeController.value.clamp(0.0, 1.0);
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      Opacity(opacity: 1.0 - p, child: _logoAsset('assets/images/Logo_2A_crop.png', Icons.shield_outlined, Colors.white)),
                      Opacity(opacity: p, child: _logoAsset('assets/images/Logo_2B_crop.png', Icons.shield, const Color(0xFF16A34A))),
                      Positioned(
                        bottom: 4,
                        child: Text('$_secondsLeft', style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 16, fontWeight: FontWeight.w800)),
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 18),
            TextButton(
              autofocus: true,
              onPressed: _cancelCountdown,
              style: TextButton.styleFrom(foregroundColor: Colors.white, minimumSize: const Size(88, 44)),
              child: const Text('Cancel', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: Colors.white, decoration: TextDecoration.underline, decorationColor: Colors.white70)),
            ),
          ],
        ),
      ),
    );
  }
}
