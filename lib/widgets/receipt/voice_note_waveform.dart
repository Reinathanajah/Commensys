import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../services/audio/voice_waveform_extractor.dart';
import 'voice_note_waveform_track.dart';

export 'voice_note_waveform_track.dart' show buildVoiceWaveformBars;

class VoiceNoteWaveformRow extends StatefulWidget {
  static const Color navyVoiceLine = Color(0xFF10326E);

  final String voiceId, label;
  final String? voiceUrl;
  final bool isPlaying, lightSurface;
  final VoidCallback onTap;
  final double progress;
  final Duration? activeDuration;
  final ValueChanged<double>? onSeek, onScrubPreview, onScrubEnd;

  const VoiceNoteWaveformRow({
    super.key, this.voiceId = '', this.voiceUrl, required this.isPlaying, required this.label, required this.onTap,
    this.progress = 0.0, this.activeDuration, this.onSeek, this.onScrubPreview, this.onScrubEnd, this.lightSurface = false,
  });

  @override
  State<VoiceNoteWaveformRow> createState() => _VoiceNoteWaveformRowState();
}

class _VoiceNoteWaveformRowState extends State<VoiceNoteWaveformRow> with SingleTickerProviderStateMixin {
  final ValueNotifier<double> _sweepProgress = ValueNotifier<double>(0.0);
  Ticker? _ticker;
  double? _dragRatio;
  bool _isDragging = false;
  DateTime? _lastPropAt, _lastSeekEmitAt;
  double _baseProgress = 0.0;

  bool get _isWidgetTest => WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');
  bool get _canScrub => widget.onSeek != null || widget.onScrubEnd != null;

  @override
  void initState() {
    super.initState();
    _baseProgress = widget.progress.clamp(0.0, 1.0);
    _sweepProgress.value = _baseProgress;
    _lastPropAt = DateTime.now();
  }
  @override
  void didChangeDependencies() { super.didChangeDependencies(); _syncTicker(); }
  @override
  void didUpdateWidget(covariant VoiceNoteWaveformRow old) {
    super.didUpdateWidget(old);
    if (_dragRatio == null) {
      final incoming = widget.progress.clamp(0.0, 1.0);
      if (!widget.isPlaying || (_baseProgress - incoming).abs() > 0.004) {
        _baseProgress = incoming; _lastPropAt = DateTime.now(); _sweepProgress.value = incoming;
      }
    }
    _syncTicker();
  }
  void _syncTicker() {
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final run = widget.isPlaying && _dragRatio == null && (widget.activeDuration?.inMilliseconds ?? 0) > 0 && !reduced && !_isWidgetTest;
    if (run && _ticker == null) { _ticker = createTicker(_onTick)..start(); }
    else if (!run && _ticker != null) { _ticker!.dispose(); _ticker = null; }
  }
  void _onTick(Duration _) {
    final durMs = widget.activeDuration?.inMilliseconds ?? 0;
    if (_dragRatio != null || durMs <= 0 || _lastPropAt == null) return;
    _sweepProgress.value = (_baseProgress + (DateTime.now().difference(_lastPropAt!).inMilliseconds / durMs)).clamp(0.0, 1.0);
  }
  double _ratioAt(Offset pos, double w) => w <= 0 ? 0.0 : (pos.dx / w).clamp(0.0, 1.0);
  void _previewRatio(double r) { _dragRatio = r; _sweepProgress.value = r; widget.onScrubPreview?.call(r); }
  void _handleDragDown(DragDownDetails d, double w) { if (_canScrub) { _previewRatio(_ratioAt(d.localPosition, w)); _syncTicker(); } }
  void _handleDragStart(DragStartDetails d, double w) {
    if (!_canScrub) return;
    _isDragging = true; _lastSeekEmitAt = DateTime.now();
    final r = _ratioAt(d.localPosition, w);
    _previewRatio(r); widget.onSeek?.call(r); _syncTicker();
  }
  void _handleDragUpdate(DragUpdateDetails d, double w) {
    if (!_canScrub) return;
    final r = _ratioAt(d.localPosition, w), now = DateTime.now();
    _previewRatio(r);
    if (_lastSeekEmitAt == null || now.difference(_lastSeekEmitAt!).inMilliseconds >= 140) { _lastSeekEmitAt = now; widget.onSeek?.call(r); }
  }
  void _commitAt(double? r) {
    _dragRatio = null;
    if (r != null) { _baseProgress = r; _lastPropAt = DateTime.now(); _sweepProgress.value = r; (widget.onScrubEnd ?? widget.onSeek)?.call(r); }
    widget.onScrubPreview?.call(-1.0); _syncTicker();
  }
  void _commitDrag() { if (!_isDragging) { _dragRatio = null; _syncTicker(); return; } _isDragging = false; _commitAt(_dragRatio); }
  void _handleTapUp(TapUpDetails d, double w) { if (_canScrub) { _isDragging = false; _commitAt(_ratioAt(d.localPosition, w)); } }
  @override
  void dispose() { _ticker?.dispose(); _sweepProgress.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final btnIcon = widget.lightSurface ? Colors.black : Colors.white;
    final playedBar = widget.lightSurface ? VoiceNoteWaveformRow.navyVoiceLine : Colors.white;
    final unplayedBar = widget.lightSurface ? const Color(0x5210326E) : const Color(0xFF94A3B8);
    final timeInk = widget.lightSurface ? Colors.black : Colors.white;

    return Row(children: [
      Semantics(
        button: true,
        label: widget.isPlaying ? 'Jeda catatan suara' : 'Putar catatan suara',
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(22),
          child: SizedBox(width: 44, height: 44, child: Align(alignment: const Alignment(-0.2, 0), child: Icon(widget.isPlaying ? Icons.pause : Icons.play_arrow, color: btnIcon, size: 22))),
        ),
      ),
      Expanded(
        child: ListenableBuilder(
          listenable: VoiceWaveformRegistry.instance,
          builder: (_, __) => VoiceWaveformBarsTrack(
            bars: buildVoiceWaveformBars(widget.voiceId, count: 48, voiceUrl: widget.voiceUrl),
            playedColor: playedBar, unplayedColor: unplayedBar,
            progressListenable: _sweepProgress, isPlaying: widget.isPlaying, canScrub: _canScrub,
            onTapUp: _handleTapUp, onDragDown: _handleDragDown, onDragStart: _handleDragStart, onDragUpdate: _handleDragUpdate, onDragCommit: _commitDrag,
          ),
        ),
      ),
      const SizedBox(width: 6),
      Text(widget.label, style: TextStyle(fontFamily: 'Arial', color: timeInk, fontSize: 11.5, fontWeight: FontWeight.w500, fontFeatures: const [FontFeature.tabularFigures()])),
    ]);
  }
}
