import 'dart:async';
import 'dart:collection';

import 'package:flutter/widgets.dart';

import '../../../models/incident.dart';
import '../../../services/app_config.dart';
import '../../../services/audio/incident_audio_player_service.dart';

const int kIncidentPhotoDecodeWidth = 960;
const int _kMaxWarmedEntries = 96;
final LinkedHashSet<String> _warmedPhotoUrls = LinkedHashSet<String>();

String resolveIncidentMediaUrl(String? raw) {
  if (raw == null || raw.isEmpty) return '';
  if (raw.startsWith('http://') || raw.startsWith('https://') || raw.startsWith('assets/') || raw.startsWith('data:')) {
    return raw;
  }
  if (raw.startsWith('/')) return '${AppConfig.baseUrl}$raw';
  return raw;
}

bool _isWidgetTestBinding() => WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');

Map<String, String>? buildMediaAuthHeaders(String? authorizationHeader) {
  final clean = authorizationHeader?.trim() ?? '';
  return clean.isEmpty ? null : <String, String>{'Authorization': clean};
}

void warmIncidentMediaBatch(
  BuildContext context,
  Iterable<Incident> incidents, {
  String? authorizationHeader,
  IncidentAudioPlayerService? audioPlayer,
  int limit = 6,
}) {
  final headers = buildMediaAuthHeaders(authorizationHeader);
  final photosToWarm = <String>[];
  var count = 0;

  for (final inc in incidents) {
    if (count >= limit) break;
    final photoUrl = resolveIncidentMediaUrl(inc.photoUrl ?? inc.mediaItems.where((m) => m['kind'] != 'video').firstOrNull?['url'] as String?);
    final voiceUrl = resolveIncidentMediaUrl(inc.voiceUrl);
    final hasAny = photoUrl.isNotEmpty || voiceUrl.isNotEmpty;
    if (!hasAny) continue;
    count++;

    if (voiceUrl.startsWith('http') && audioPlayer != null) {
      unawaited(audioPlayer.prefetch(voiceUrl, authorizationHeader: authorizationHeader));
    }
    if (photoUrl.startsWith('http') && !_isWidgetTestBinding()) {
      final cacheKey = '$photoUrl|${authorizationHeader ?? ''}';
      if (!_warmedPhotoUrls.contains(cacheKey)) {
        while (_warmedPhotoUrls.length >= _kMaxWarmedEntries) {
          _warmedPhotoUrls.remove(_warmedPhotoUrls.first);
        }
        _warmedPhotoUrls.add(cacheKey);
        photosToWarm.add(photoUrl);
      }
    }
  }

  if (photosToWarm.isEmpty) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    for (final url in photosToWarm) {
      final provider = ResizeImage.resizeIfNeeded(
        kIncidentPhotoDecodeWidth,
        null,
        NetworkImage(url, headers: headers),
      );
      unawaited(precacheImage(provider, context, onError: (_, __) {}));
    }
  });
}
