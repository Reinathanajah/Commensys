import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app_error_logger.dart';
import 'audio_playback_backend.dart';
import 'audio_prefetch_cache.dart';

class IncidentAudioPlayerService extends ChangeNotifier {
  final AudioPlaybackBackend _backend;
  final AudioPrefetchCache _prefetchCache;
  final bool _allowPrefetch;
  final List<StreamSubscription<dynamic>> _subs = [];

  String? _playingVoiceId, _errorMessage;
  bool _isPlaying = false, _isLoading = false, _soundEnabled = true, _disposed = false;
  Duration _position = Duration.zero, _duration = Duration.zero;
  Duration? _fallbackDuration;
  double? _pendingSeekRatio;
  int _opEpoch = 0;

  IncidentAudioPlayerService({AudioPlaybackBackend? backend, AudioPrefetchCache? prefetchCache})
      : _backend = backend ?? PlatformAudioPlaybackBackend(),
        _prefetchCache = prefetchCache ?? AudioPrefetchCache(),
        _allowPrefetch = prefetchCache != null || backend == null {
    _subs.addAll([
      _backend.onPositionChanged.listen((pos) {
        if ((_isLoading || _pendingSeekRatio != null) && pos == Duration.zero && _position > Duration.zero) return;
        _position = pos; _notify();
      }),
      _backend.onDurationChanged.listen(_handleDurationChanged),
      _backend.onComplete.listen((_) {
        _isPlaying = _isLoading = false; _position = Duration.zero;
        _playingVoiceId = _pendingSeekRatio = _fallbackDuration = null; _notify();
      }),
      _backend.onError.listen((msg) { _isPlaying = _isLoading = false; _errorMessage = msg; _notify(); }),
    ]);
  }

  void _handleDurationChanged(Duration dur) {
    _duration = dur;
    final pending = _pendingSeekRatio, effDur = _resolveTotal(null);
    if (pending != null && effDur > Duration.zero) {
      _pendingSeekRatio = null;
      unawaited(seek(Duration(milliseconds: (pending.clamp(0.0, 1.0) * effDur.inMilliseconds).round())));
    } else { _notify(); }
  }

  String? get playingVoiceId => _playingVoiceId;
  bool get isPlaying => _isPlaying;
  bool get isLoading => _isLoading;
  Duration get position => _position;
  Duration get duration => _duration;
  String? get errorMessage => _errorMessage;
  bool get isSoundEnabled => _soundEnabled;
  Duration effectiveDurationFor(String voiceId, Duration? fallback) =>
      (_playingVoiceId == voiceId && _duration > Duration.zero) ? _duration : (fallback ?? Duration.zero);

  Future<void> setSoundEnabled(bool enabled) async {
    _soundEnabled = enabled;
    if (!enabled && (_isPlaying || _isLoading)) { await pause(); } else { _notify(); }
  }
  Future<void> prefetch(String url, {String? authorizationHeader}) async {
    if (_disposed || !_allowPrefetch || url.isEmpty || url.startsWith('data:')) return;
    await _prefetchCache.prefetch(url, authorizationHeader: authorizationHeader);
  }
  Future<void> togglePlay({required String voiceId, required String url, String? authorizationHeader}) async {
    if (!_soundEnabled) { _errorMessage = 'Suara dinonaktifkan di Pengaturan.'; _notify(); return; }
    _errorMessage = null;
    if (_playingVoiceId == voiceId) { if (_isPlaying) { await pause(); } else { await resume(); } return; }
    await _startPlayback(voiceId: voiceId, url: url, authorizationHeader: authorizationHeader);
  }
  Duration _resolveTotal(Duration? hint) {
    final h = hint ?? _fallbackDuration;
    final okLive = _duration >= const Duration(seconds: 1) && (h == null || h <= const Duration(seconds: 2) || _duration.inMilliseconds >= (h.inMilliseconds * 0.5).round());
    return okLive ? _duration : (h ?? _duration);
  }
  Future<void> seekRatio(String voiceId, double ratio, {Duration? fallbackDuration}) async {
    if (_playingVoiceId != voiceId) return;
    final clamped = ratio.clamp(0.0, 1.0), total = _resolveTotal(fallbackDuration);
    if (total <= Duration.zero) { _pendingSeekRatio = clamped; return; }
    _pendingSeekRatio = null;
    final target = Duration(milliseconds: (clamped * total.inMilliseconds).round());
    _position = target; _notify();
    await _backend.seek(target);
  }
  Future<void> scrubAndPlay({required String voiceId, required String url, required double ratio, Duration? fallbackDuration, String? authorizationHeader}) async {
    if (!_soundEnabled) { _errorMessage = 'Suara dinonaktifkan di Pengaturan.'; _notify(); return; }
    final clamped = ratio.clamp(0.0, 1.0);
    _errorMessage = null;
    if (_playingVoiceId == voiceId) { await seekRatio(voiceId, clamped, fallbackDuration: fallbackDuration); if (!_isPlaying) await resume(); return; }
    await _startPlayback(voiceId: voiceId, url: url, authorizationHeader: authorizationHeader, initialSeekRatio: clamped, fallbackDuration: fallbackDuration);
  }
  Future<void> _startPlayback({required String voiceId, required String url, String? authorizationHeader, double? initialSeekRatio, Duration? fallbackDuration}) async {
    final epoch = ++_opEpoch;
    _playingVoiceId = voiceId; _isLoading = true; _isPlaying = false;
    _fallbackDuration = fallbackDuration; _pendingSeekRatio = initialSeekRatio;
    _position = (initialSeekRatio != null && fallbackDuration != null && fallbackDuration > Duration.zero)
        ? Duration(milliseconds: (initialSeekRatio * fallbackDuration.inMilliseconds).round())
        : Duration.zero;
    _duration = Duration.zero;
    _notify();
    await _backend.stop();
    if (_disposed || epoch != _opEpoch) return;
    try {
      final cachedUri = _allowPrefetch ? _prefetchCache.lookupCachedDataUri(url) : null;
      await _backend.play(cachedUri ?? url, authorizationHeader: cachedUri != null ? null : authorizationHeader);
      if (_disposed || epoch != _opEpoch) return;
      if (_allowPrefetch && cachedUri == null) unawaited(prefetch(url, authorizationHeader: authorizationHeader));
      _isLoading = false; _isPlaying = true;
      final target = _pendingSeekRatio, effDur = _resolveTotal(fallbackDuration);
      if (target != null && effDur > Duration.zero) {
        _pendingSeekRatio = null;
        await seek(Duration(milliseconds: (target * effDur.inMilliseconds).round()));
      } else { _notify(); }
    } on UnsupportedError catch (exc, st) {
      _handlePlayError(epoch, exc, st);
    } on StateError catch (exc, st) {
      _handlePlayError(epoch, exc, st);
    } on Exception catch (exc, st) {
      _handlePlayError(epoch, exc, st);
    }
  }

  void _handlePlayError(int epoch, Object exc, StackTrace st) {
    recordHandledError('audio.player_service', exc, st);
    if (_disposed || epoch != _opEpoch) return;
    _isLoading = _isPlaying = false;
    _playingVoiceId = _pendingSeekRatio = null;
    _errorMessage = exc.toString();
    _notify();
  }
  Future<void> pause() async { _opEpoch++; await _backend.pause(); _isPlaying = false; _notify(); }
  Future<void> resume() async { if (_playingVoiceId == null) return; await _backend.resume(); _isPlaying = true; _notify(); }
  Future<void> seek(Duration position) async { _pendingSeekRatio = null; await _backend.seek(position); _position = position; _notify(); }
  Future<void> stop() async {
    _opEpoch++; await _backend.stop();
    _isPlaying = _isLoading = false; _position = Duration.zero;
    _playingVoiceId = _pendingSeekRatio = _fallbackDuration = null; _notify();
  }
  void _notify() { if (!_disposed) notifyListeners(); }
  @override
  void dispose() {
    _disposed = true; for (final s in _subs) { s.cancel(); }
    _subs.clear(); _backend.dispose(); super.dispose();
  }
}
