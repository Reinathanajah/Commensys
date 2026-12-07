import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/audio/incident_audio_player_service.dart';
import '../../theme/app_tokens.dart';
import 'voice_note_waveform.dart';

Duration? parseVoiceDurationLabel(String? raw) {
  final parts = (raw ?? '').trim().split(':');
  if (parts.length != 2) return null;
  final m = int.tryParse(parts[0]), s = int.tryParse(parts[1]);
  if (m == null || s == null || m < 0 || s < 0) return null;
  return Duration(minutes: m, seconds: s);
}

class VoiceNotePlayerTile extends StatefulWidget {
  final String voiceId;
  final String? voiceUrl, voiceDuration, authorizationHeader;
  final IncidentAudioPlayerService? audioPlayer;
  final VoidCallback? onPlayVoice, onToggleFallback;
  final bool localFallbackPlaying, lightSurface;
  final double widthFactor;

  const VoiceNotePlayerTile({
    super.key,
    this.voiceId = 'voice',
    this.voiceUrl,
    this.voiceDuration,
    this.authorizationHeader,
    this.audioPlayer,
    this.onPlayVoice,
    this.localFallbackPlaying = false,
    this.onToggleFallback,
    this.lightSurface = false,
    this.widthFactor = 0.6,
  });

  @override
  State<VoiceNotePlayerTile> createState() => _VoiceNotePlayerTileState();
}

class _VoiceNotePlayerTileState extends State<VoiceNotePlayerTile> {
  String? _lastPrefetchKey;
  double? _scrubRatio;

  @override
  void initState() { super.initState(); _maybePrefetch(); }

  @override
  void didUpdateWidget(covariant VoiceNotePlayerTile oldWidget) { super.didUpdateWidget(oldWidget); _maybePrefetch(); }

  void _maybePrefetch() {
    final player = widget.audioPlayer, url = widget.voiceUrl?.trim() ?? '';
    if (player == null || url.isEmpty || !url.startsWith('http')) return;
    final key = '${identityHashCode(player)}|$url|${widget.authorizationHeader ?? ''}';
    if (key == _lastPrefetchKey) return;
    _lastPrefetchKey = key;
    unawaited(player.prefetch(url, authorizationHeader: widget.authorizationHeader));
  }

  Duration _resolveEffectiveDuration(IncidentAudioPlayerService player, bool active, Duration? parsedHint) {
    final liveDur = player.duration;
    final halfHint = parsedHint != null ? Duration(milliseconds: (parsedHint.inMilliseconds * 0.5).round()) : Duration.zero;
    final useLiveDur = active &&
        liveDur >= const Duration(seconds: 1) &&
        (parsedHint == null || parsedHint <= const Duration(seconds: 2) || liveDur >= halfHint);
    if (useLiveDur) return liveDur;
    return parsedHint ?? (active ? liveDur : Duration.zero);
  }

  String _resolveDisplayLabel({
    required IncidentAudioPlayerService player,
    required bool active,
    required bool isPlaying,
    required Duration effDur,
  }) {
    final durMs = effDur.inMilliseconds;
    final scrub = _scrubRatio;
    if (scrub != null && durMs > 0) {
      return _fmt(Duration(milliseconds: (scrub * durMs).round()));
    }
    if (isPlaying || (active && player.isLoading && player.position > Duration.zero)) {
      return _fmt(player.position);
    }
    return effDur > Duration.zero ? _fmt(effDur) : (widget.voiceDuration ?? '00:05');
  }

  Widget _buildSyncedPlayerBox(BuildContext context, IncidentAudioPlayerService player, Duration? parsedHint) {
    final active = player.playingVoiceId == widget.voiceId;
    final isPlaying = active && player.isPlaying;
    final effDur = _resolveEffectiveDuration(player, active, parsedHint);
    final durMs = effDur.inMilliseconds;
    final progress = (active && durMs > 0) ? (player.position.inMilliseconds / durMs).clamp(0.0, 1.0) : 0.0;
    final hasUrl = (widget.voiceUrl ?? '').trim().isNotEmpty;
    return _buildBox(
      context,
      isPlaying: isPlaying,
      progress: progress,
      activeDuration: effDur > Duration.zero ? effDur : null,
      onSeek: hasUrl ? (r) => player.seekRatio(widget.voiceId, r, fallbackDuration: parsedHint) : null,
      onScrubEnd: hasUrl
          ? (r) => player.scrubAndPlay(
                voiceId: widget.voiceId,
                url: widget.voiceUrl!,
                ratio: r,
                fallbackDuration: parsedHint,
                authorizationHeader: widget.authorizationHeader,
              )
          : null,
      error: active ? player.errorMessage : null,
      label: _resolveDisplayLabel(player: player, active: active, isPlaying: isPlaying, effDur: effDur),
    );
  }

  @override
  Widget build(BuildContext context) {
    final player = widget.audioPlayer;
    final parsedHint = parseVoiceDurationLabel(widget.voiceDuration);
    if (player == null) {
      return _buildBox(context, isPlaying: widget.localFallbackPlaying, error: null, label: widget.voiceDuration ?? '00:05', activeDuration: parsedHint);
    }
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) => _buildSyncedPlayerBox(context, player, parsedHint),
    );
  }

  Widget _buildBox(
    BuildContext context, {
    required bool isPlaying,
    double progress = 0.0,
    Duration? activeDuration,
    ValueChanged<double>? onSeek,
    ValueChanged<double>? onScrubEnd,
    required String? error,
    required String label,
  }) {
    final errColor = widget.lightSurface ? AppTokens.p1Text : const Color(0xFFFCA5A5);
    final clamped = widget.widthFactor.clamp(0.3, 1.0);
    Widget row = VoiceNoteWaveformRow(
      voiceId: widget.voiceId, voiceUrl: widget.voiceUrl, isPlaying: isPlaying, label: label,
      progress: progress, activeDuration: activeDuration,
      onSeek: onSeek, onScrubEnd: onScrubEnd,
      onScrubPreview: onSeek == null && onScrubEnd == null ? null : (r) => setState(() => _scrubRatio = r < 0 ? null : r),
      lightSurface: widget.lightSurface, onTap: () => _handleTap(context),
    );
    if (clamped < 0.999) row = Align(alignment: Alignment.centerLeft, child: FractionallySizedBox(widthFactor: clamped, child: row));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        row,
        if (error != null && error.isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 4), child: Text(error, style: TextStyle(fontFamily: 'Arial', color: errColor, fontSize: 10.5))),
      ]),
    );
  }

  void _handleTap(BuildContext context) {
    final url = widget.voiceUrl;
    if (widget.audioPlayer != null && url != null && url.isNotEmpty) {
      widget.audioPlayer!.togglePlay(voiceId: widget.voiceId, url: url, authorizationHeader: widget.authorizationHeader);
      return;
    }
    if (widget.onPlayVoice != null) { widget.onPlayVoice!.call(); widget.onToggleFallback?.call(); return; }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Audio tercatat pada server dan menunggu unduhan media.'), duration: Duration(seconds: 2)),
    );
  }

  String _fmt(Duration d) => '${d.inMinutes.remainder(60).toString().padLeft(2, '0')}:${d.inSeconds.remainder(60).toString().padLeft(2, '0')}';
}
