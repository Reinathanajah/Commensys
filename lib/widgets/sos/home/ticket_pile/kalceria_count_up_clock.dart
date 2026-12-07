import 'dart:async';

import 'package:flutter/material.dart';

/// Kalceria EventPopup mini solid-black circular clock icon with white L-shaped hands.
class KalceriaClockIcon extends StatelessWidget {
  final double size;

  const KalceriaClockIcon({super.key, this.size = 14});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(size: Size.square(size), painter: _KalceriaClockPainter());
  }
}

class _KalceriaClockPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.shortestSide / 2) * 0.95;
    canvas.drawCircle(center, radius, Paint()..color = Colors.black);
    final scale = size.shortestSide / 24.0;
    final hands = Path()
      ..moveTo(12.0 * scale, 6.5 * scale)
      ..lineTo(12.0 * scale, 12.0 * scale)
      ..lineTo(15.5 * scale, 15.5 * scale);
    canvas.drawPath(
      hands,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2 * scale
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _KalceriaClockPainter oldDelegate) => false;
}

/// Live HH:MM:SS count-up timer matching Kalceria EventCard calculateUptime; freezes on terminal state.
class HomeTicketCountUpClock extends StatefulWidget {
  final DateTime createdAt;
  final bool isFinished;
  final Map<String, String> stageTimestamps;
  final DateTime Function()? nowProvider;

  const HomeTicketCountUpClock({
    super.key,
    required this.createdAt,
    required this.isFinished,
    this.stageTimestamps = const {},
    this.nowProvider,
  });

  @override
  State<HomeTicketCountUpClock> createState() => _HomeTicketCountUpClockState();
}

class _HomeTicketCountUpClockState extends State<HomeTicketCountUpClock> {
  Timer? _timer;
  DateTime? _frozenEnd;

  DateTime _now() => widget.nowProvider?.call() ?? DateTime.now();

  DateTime? _parseTerminalTimestamp() {
    final raw = widget.stageTimestamps['resolved'] ?? widget.stageTimestamps['cancelled'] ?? widget.stageTimestamps['closed'];
    return raw == null ? null : DateTime.tryParse(raw);
  }

  void _syncClock() {
    if (widget.isFinished) {
      _timer?.cancel();
      _timer = null;
      _frozenEnd = _parseTerminalTimestamp() ?? _frozenEnd ?? _now();
      return;
    }
    _frozenEnd = null;
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void initState() {
    super.initState();
    _syncClock();
  }

  @override
  void didUpdateWidget(covariant HomeTicketCountUpClock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isFinished != widget.isFinished || oldWidget.createdAt != widget.createdAt || oldWidget.stageTimestamps != widget.stageTimestamps) {
      _syncClock();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static String formatCountUp(DateTime start, DateTime end) {
    final diff = end.difference(start);
    final totalSec = diff.isNegative ? 0 : diff.inSeconds;
    final h = (totalSec ~/ 3600).toString().padLeft(2, '0');
    final m = ((totalSec % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (totalSec % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final end = widget.isFinished ? (_frozenEnd ?? _now()) : _now();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const KalceriaClockIcon(size: 14),
        const SizedBox(width: 5),
        Text(
          formatCountUp(widget.createdAt, end),
          style: const TextStyle(
            fontFamily: 'Arial',
            color: Colors.black,
            fontSize: 11.5,
            fontWeight: FontWeight.w400,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
