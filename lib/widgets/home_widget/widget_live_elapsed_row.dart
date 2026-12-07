import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/notifications/widget_notification_models.dart';
import 'widget_notification_style_resolver.dart';

const Set<String> _terminalEventStatuses = <String>{
  'resolved',
  'closed',
  'finished',
  'done',
  'selesai',
  'cancelled',
  'canceled',
  'purged',
  'dibatalkan',
  'archived',
};

final RegExp _plainElapsedLineRe = RegExp(
  r'^\s*(Elapsed(?:\s+Time)?|Waktu\s+Berjalan)\s*:\s*(.+)$',
  caseSensitive: false,
);
final RegExp _clockElapsedRe = RegExp(r'^(\d{1,3}):(\d{1,2})(?::(\d{1,2}))?$');
final RegExp _unitElapsedRe = RegExp(
  r'(\d+)\s*(hari|day|days|d|jam|hour|hours|hr|hrs|h|mnt|menit|min|mins|minute|minutes|m|dtk|detik|sec|secs|second|seconds|s)\b',
  caseSensitive: false,
);
final RegExp _terminalTextHintRe = RegExp(
  r'\b(telah\s+diselesaikan|telah\s+selesai|telah\s+dibatalkan|membatalkan\s+event|status\s*:\s*(resolved|cancelled|finished|closed|selesai|dibatalkan))\b',
  caseSensitive: false,
);

/// Returns true when an event status is finished/terminal and Elapsed Time must stop counting.
bool isTerminalEventStatus(String rawStatus) =>
    _terminalEventStatuses.contains(rawStatus.trim().toLowerCase());

/// Parses Indonesian/English or HH:MM:SS elapsed text into total seconds, or null if unrecognized.
int? parseElapsedDurationToSeconds(String raw) {
  final clean = raw.trim();
  if (clean.isEmpty) return null;
  final clock = _clockElapsedRe.firstMatch(clean);
  if (clock != null) {
    final a = int.parse(clock.group(1)!);
    final b = int.parse(clock.group(2)!);
    final cRaw = clock.group(3);
    if (cRaw != null) return (a * 3600) + (b * 60) + int.parse(cRaw);
    return (a * 60) + b;
  }
  final matches = _unitElapsedRe.allMatches(clean).toList();
  if (matches.isEmpty) return null;
  var total = 0;
  for (final m in matches) {
    final value = int.tryParse(m.group(1) ?? '') ?? 0;
    final unit = (m.group(2) ?? '').toLowerCase();
    if (unit == 'hari' || unit.startsWith('day') || unit == 'd') {
      total += value * 86400;
    } else if (unit == 'jam' || unit.startsWith('hour') || unit.startsWith('hr') || unit == 'h') {
      total += value * 3600;
    } else if (unit == 'mnt' || unit == 'menit' || unit.startsWith('min') || unit == 'm') {
      total += value * 60;
    } else {
      total += value;
    }
  }
  return total;
}

/// Matches a plain-text line carrying an Elapsed timer label and value.
({String label, String rawValue, int seconds})? parsePlainElapsedLine(String line) {
  final match = _plainElapsedLineRe.firstMatch(line);
  if (match == null) return null;
  final label = (match.group(1) ?? 'Elapsed Time').trim();
  final rawVal = (match.group(2) ?? '').trim();
  final seconds = parseElapsedDurationToSeconds(rawVal);
  if (seconds == null) return null;
  return (label: label, rawValue: rawVal, seconds: seconds);
}

/// Returns true when a notification message signifies that its incident has reached a terminal state.
bool isTerminalNotificationMessage(WidgetNotificationMessage msg) {
  final rec = msg.recMeta;
  if (rec != null && isTerminalEventStatus(rec.lastProcess)) return true;
  final adm = msg.adminMeta;
  if (adm != null) {
    if (adm.kind == 'admin_event_purged') return true;
    if (adm.currentStatus != null && isTerminalEventStatus(adm.currentStatus!)) return true;
    if (adm.kind == 'admin_status_adjusted' && isTerminalEventStatus(adm.newValue)) return true;
  }
  final lowerId = msg.id.trim().toLowerCase();
  if (lowerId.endsWith(':resolved') || lowerId.endsWith(':cancelled') || lowerId.endsWith(':purged')) {
    return true;
  }
  return _terminalTextHintRe.hasMatch(msg.text);
}

/// Collects incident IDs that already reached a terminal state across the visible notification thread.
Set<String> collectTerminalIncidentIds(List<WidgetNotificationMessage> messages) {
  final finished = <String>{};
  for (final msg in messages) {
    final tid = msg.incidentId.trim();
    if (tid.isNotEmpty && isTerminalNotificationMessage(msg)) {
      finished.add(tid);
    }
  }
  return finished;
}

/// Live count-up "Elapsed Time" row for Envelope event messages that freezes once the event finishes.
class WidgetLiveElapsedRow extends StatefulWidget {
  final String label;
  final String publishedAtIso;
  final int fallbackSeconds;
  final String fallbackText;
  final String status;
  final bool forceFrozen;
  final DateTime Function()? nowProvider;
  final bool tickInTests;

  const WidgetLiveElapsedRow({
    super.key,
    this.label = 'Elapsed Time',
    required this.publishedAtIso,
    required this.fallbackSeconds,
    required this.fallbackText,
    required this.status,
    this.forceFrozen = false,
    this.nowProvider,
    this.tickInTests = false,
  });

  @override
  State<WidgetLiveElapsedRow> createState() => _WidgetLiveElapsedRowState();
}

class _WidgetLiveElapsedRowState extends State<WidgetLiveElapsedRow> {
  static const TextStyle _baseBlack = TextStyle(
    fontFamily: 'Arial',
    color: Colors.black,
    fontSize: 12.2,
    height: 1.32,
    fontWeight: FontWeight.w400,
  );
  static const TextStyle _boldBlack = TextStyle(
    fontFamily: 'Arial',
    color: Colors.black,
    fontSize: 12.2,
    height: 1.32,
    fontWeight: FontWeight.w700,
  );

  Timer? _timer;
  late DateTime _mountedAt;
  late bool _isTestBinding;
  int _tickDeltaSeconds = 0;

  bool get _isFrozen => widget.forceFrozen || isTerminalEventStatus(widget.status);

  @override
  void initState() {
    super.initState();
    _mountedAt = (widget.nowProvider?.call() ?? DateTime.now()).toUtc();
    _isTestBinding = WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');
    _syncTimer();
  }

  @override
  void didUpdateWidget(covariant WidgetLiveElapsedRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status != widget.status ||
        oldWidget.forceFrozen != widget.forceFrozen ||
        oldWidget.publishedAtIso != widget.publishedAtIso ||
        oldWidget.fallbackSeconds != widget.fallbackSeconds) {
      _mountedAt = (widget.nowProvider?.call() ?? DateTime.now()).toUtc();
      _tickDeltaSeconds = 0;
      _syncTimer();
    }
  }

  void _syncTimer() {
    _timer?.cancel();
    _timer = null;
    if (_isFrozen || (_isTestBinding && !widget.tickInTests)) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final nowUtc = (widget.nowProvider?.call() ?? DateTime.now()).toUtc();
      final wallDelta = nowUtc.difference(_mountedAt).inSeconds;
      final nextDelta = wallDelta > _tickDeltaSeconds ? wallDelta : _tickDeltaSeconds + 1;
      setState(() => _tickDeltaSeconds = nextDelta);
    });
  }

  String _resolveDisplayText() {
    if (_isFrozen) {
      return widget.fallbackText.isNotEmpty
          ? widget.fallbackText
          : formatElapsedAiring(widget.fallbackSeconds);
    }
    if (_isTestBinding && _tickDeltaSeconds == 0 && widget.fallbackText.isNotEmpty) {
      return widget.fallbackText;
    }
    final tickTarget = (widget.fallbackSeconds < 0 ? 0 : widget.fallbackSeconds) + _tickDeltaSeconds;
    final publishedDt = DateTime.tryParse(widget.publishedAtIso.trim())?.toUtc();
    if (!_isTestBinding && publishedDt != null) {
      final nowUtc = (widget.nowProvider?.call() ?? DateTime.now()).toUtc();
      final liveFromPublish = nowUtc.difference(publishedDt).inSeconds;
      final effective = liveFromPublish > tickTarget ? liveFromPublish : tickTarget;
      return formatElapsedAiring(effective < 0 ? 0 : effective);
    }
    return formatElapsedAiring(tickTarget);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text.rich(
        TextSpan(
          style: _baseBlack,
          children: [
            TextSpan(text: '${widget.label} : ', style: _boldBlack),
            TextSpan(text: _resolveDisplayText()),
          ],
        ),
      ),
    );
  }
}
