import 'dart:async';
import 'dart:convert';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../app_error_logger.dart';
import 'audio_playback_interface.dart';
import 'macos_audio_helper.dart';

export 'audio_playback_interface.dart';

class PlatformAudioPlaybackBackend implements AudioPlaybackBackend {
  final AudioPlayer? _injectedPlayer;
  AudioPlayer? _player;
  final _posController = StreamController<Duration>.broadcast();
  final _durController = StreamController<Duration>.broadcast();
  final _doneController = StreamController<void>.broadcast();
  final _errController = StreamController<String>.broadcast();
  final List<StreamSubscription<dynamic>> _subs = [];
  bool _disposed = false;

  PlatformAudioPlaybackBackend({AudioPlayer? player}) : _injectedPlayer = player {
    if (player != null) _attachPlayer(player);
  }

  AudioPlayer _ensurePlayer() {
    if (_player != null) return _player!;
    final created = _injectedPlayer ?? AudioPlayer();
    unawaited(created.setReleaseMode(ReleaseMode.stop).catchError((Object err) {
      ignoreExpectedCleanup('audio.release_mode', err);
    }));
    _attachPlayer(created);
    return created;
  }

  void _attachPlayer(AudioPlayer player) {
    _player = player;
    _subs.addAll([
      player.onPositionChanged.listen((p) { if (!_disposed) _posController.add(p); }),
      player.onDurationChanged.listen((d) { if (!_disposed) _durController.add(d); }),
      player.onPlayerComplete.listen((_) { if (!_disposed) _doneController.add(null); }),
    ]);
  }

  @override Stream<Duration> get onPositionChanged => _posController.stream;
  @override Stream<Duration> get onDurationChanged => _durController.stream;
  @override Stream<void> get onComplete => _doneController.stream;
  @override Stream<String> get onError => _errController.stream;

  @override
  Future<void> play(String url, {String? authorizationHeader}) async {
    await stop();
    try {
      final player = _ensurePlayer();
      if (url.startsWith('data:audio/')) {
        final commaIdx = url.indexOf(',');
        final header = commaIdx > 5 ? url.substring(5, commaIdx) : 'audio/webm;base64';
        final mime = header.split(';').first;
        final rawB64 = commaIdx >= 0 ? url.substring(commaIdx + 1) : '';
        await player.play(BytesSource(base64Decode(rawB64), mimeType: mime));
        return;
      }
      final target = resolveAuthenticatedAudioUrl(url, authorizationHeader: authorizationHeader);
      await player.play(UrlSource(target));
    } on MissingPluginException {
      throw UnsupportedError('Pemutar audio tidak tersedia pada lingkungan ini.');
    } on FormatException catch (err, st) {
      recordHandledError('audio.playback_backend', err, st);
      if (!_disposed) _errController.add(err.toString());
      rethrow;
    } on StateError catch (err, st) {
      recordHandledError('audio.playback_backend', err, st);
      if (!_disposed) _errController.add(err.toString());
      rethrow;
    } on Exception catch (err, st) {
      recordHandledError('audio.playback_backend', err, st);
      if (!_disposed) _errController.add(err.toString());
      rethrow;
    }
  }

  @override
  Future<void> pause() async {
    final player = _player;
    if (player == null) return;
    try {
      await player.pause();
    } on MissingPluginException {
      debugPrint('[AudioPlayback] pause ignored (missing plugin)');
    }
  }

  @override
  Future<void> resume() async {
    final player = _player;
    if (player == null) return;
    try {
      await player.resume();
    } on MissingPluginException {
      debugPrint('[AudioPlayback] resume ignored (missing plugin)');
    }
  }

  @override
  Future<void> seek(Duration position) async {
    final player = _player;
    if (player != null) {
      try {
        await player.seek(position).timeout(const Duration(milliseconds: 600), onTimeout: () {});
      } on MissingPluginException {
        debugPrint('[AudioPlayback] seek ignored (missing plugin)');
      }
    }
    if (!_disposed) _posController.add(position);
  }

  @override
  Future<void> stop() async {
    final player = _player;
    if (player == null) return;
    try {
      await player.stop();
    } on MissingPluginException {
      debugPrint('[AudioPlayback] stop ignored (missing plugin)');
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stop();
    for (final sub in _subs) { await sub.cancel(); }
    _subs.clear();
    final player = _player;
    _player = null;
    if (player != null) {
      try { await player.dispose(); } on MissingPluginException { debugPrint('[AudioPlayback] dispose ignored (missing plugin)'); }
    }
    await Future.wait([_posController.close(), _durController.close(), _doneController.close(), _errController.close()]);
  }
}
