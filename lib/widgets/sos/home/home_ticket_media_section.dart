import 'package:flutter/material.dart';

import '../../../models/incident.dart';
import '../../../services/audio/incident_audio_player_service.dart';
import '../../../services/media/avatar_crop_processor.dart';
import '../../../theme/app_tokens.dart';
import '../../camera/kalceria_video_trimmer_bar.dart';
import '../../receipt/evidence_photo_modal.dart';
import '../../receipt/evidence_video_modal.dart';
import '../../receipt/voice_note_player_tile.dart';
import '../drawer/io/file_photo_preview.dart';
import 'incident_media_prefetch.dart';

const double _kDetailBoxSize = 80.0;

class HomeTicketMediaSection extends StatelessWidget {
  final Incident incident;
  final IncidentAudioPlayerService? audioPlayer;
  final String? authorizationHeader;

  const HomeTicketMediaSection({super.key, required this.incident, this.audioPlayer, this.authorizationHeader});

  Widget _photoErrorBox() => Container(
        color: AppTokens.surfaceIceTint, alignment: Alignment.center,
        child: const Icon(Icons.broken_image_outlined, color: Color(0xFF475569), size: 22),
      );

  Widget _buildPhotoChild(String photoUrl, Map<String, String>? headers) {
    if (photoUrl.startsWith('http')) {
      return Image.network(
        photoUrl, headers: headers, fit: BoxFit.cover, cacheWidth: kIncidentPhotoDecodeWidth,
        filterQuality: FilterQuality.medium, gaplessPlayback: true,
        frameBuilder: (_, child, frame, wasSync) => (wasSync || frame != null) ? child : const DecoratedBox(decoration: BoxDecoration(color: AppTokens.surfaceIceTint)),
        errorBuilder: (_, __, ___) => _photoErrorBox(),
      );
    }
    if (photoUrl.startsWith('data:image/')) {
      final bytes = decodeBase64AvatarUri(photoUrl);
      if (bytes != null) return Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => _photoErrorBox());
    }
    if (photoUrl.startsWith('assets/')) return Image.asset(photoUrl, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _photoErrorBox());
    return buildFilePhotoPreview(photoUrl);
  }

  Widget _buildSquareVideoBox(BuildContext context, String url, Map<String, dynamic> meta, int idx) {
    final dur = meta['duration_s'] is num ? formatMediaDuration((meta['duration_s'] as num).toDouble()) : '';
    final name = (meta['file_name'] as String?)?.trim();
    return Semantics(
      button: true,
      label: 'Putar video bukti ${incident.title}',
      child: InkWell(
        key: Key('home_ticket_video_${incident.id}_$idx'),
        onTap: () => showEvidenceVideoModal(context, videoUrl: url, title: name?.isNotEmpty == true ? name! : incident.title, durationLabel: dur.isEmpty ? null : dur, authorizationHeader: authorizationHeader),
        borderRadius: BorderRadius.circular(10),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: _kDetailBoxSize, height: _kDetailBoxSize,
            decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(10), border: Border.all(color: AppTokens.cardBorderSoft)),
            child: Stack(fit: StackFit.expand, children: [
              const Center(child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 36)),
              if (dur.isNotEmpty)
                Positioned(
                  left: 4,
                  right: 4,
                  bottom: 4,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.videocam_rounded,
                        color: Colors.white,
                        size: 11,
                        shadows: [Shadow(color: Color(0xE6000000), blurRadius: 4, offset: Offset(0, 1))],
                      ),
                      const SizedBox(width: 3),
                      Flexible(
                        child: Text(
                          dur,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.clip,
                          style: const TextStyle(
                            fontFamily: 'Arial',
                            color: Colors.white,
                            fontSize: 10.0,
                            fontWeight: FontWeight.w700,
                            shadows: [Shadow(color: Color(0xE6000000), blurRadius: 4, offset: Offset(0, 1))],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    warmIncidentMediaBatch(context, [incident], authorizationHeader: authorizationHeader, audioPlayer: audioPlayer, limit: 1);
    final items = incident.resolvedMediaItems;
    final voiceUrl = resolveIncidentMediaUrl(incident.voiceUrl);
    final hasVoice = incident.isVoiceNote || voiceUrl.isNotEmpty;
    if (items.isEmpty && !hasVoice) return const SizedBox.shrink();
    final headers = buildMediaAuthHeaders(authorizationHeader);
    var firstPhotoTagged = false;

    final gridTiles = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      final url = resolveIncidentMediaUrl(items[i]['url'] as String?);
      if (url.isEmpty) continue;
      if (items[i]['kind'] == 'video') {
        gridTiles.add(_buildSquareVideoBox(context, url, items[i], i));
        continue;
      }
      final key = !firstPhotoTagged ? () { firstPhotoTagged = true; return Key('home_ticket_photo_${incident.id}'); }() : Key('home_ticket_photo_${incident.id}_$i');
      gridTiles.add(Semantics(
        button: true, label: 'Perbesar foto bukti ${incident.title}',
        child: InkWell(
          key: key,
          onTap: () => showEvidencePhotoModal(context, photoUrl: url, title: incident.title, authorizationHeader: authorizationHeader),
          borderRadius: BorderRadius.circular(10),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Container(
              width: _kDetailBoxSize, height: _kDetailBoxSize,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: AppTokens.cardBorderSoft)),
              child: _buildPhotoChild(url, headers),
            ),
          ),
        ),
      ));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min,
      children: [
        if (gridTiles.isNotEmpty) Wrap(spacing: 10, runSpacing: 10, children: gridTiles),
        if (gridTiles.isNotEmpty && hasVoice) const SizedBox(height: 10),
        if (hasVoice) VoiceNotePlayerTile(
          key: Key('home_ticket_voice_${incident.id}'), voiceId: incident.id, voiceUrl: voiceUrl.isNotEmpty ? voiceUrl : null,
          voiceDuration: incident.voiceDuration ?? '00:05', authorizationHeader: authorizationHeader, audioPlayer: audioPlayer, lightSurface: true,
        ),
      ],
    );
  }
}
