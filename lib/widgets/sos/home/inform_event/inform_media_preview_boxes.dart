import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../services/audio/incident_audio_player_service.dart';
import '../../../../services/media/media_capture_types.dart';
import '../../../receipt/voice_note_player_tile.dart';
import '../../drawer/photo_thumbnail_badge.dart';

class InformPhotoPreviewBox extends StatelessWidget {
  final CapturedPhoto photo;
  final VoidCallback? onRecrop;
  final VoidCallback onRemove;

  const InformPhotoPreviewBox({
    super.key,
    required this.photo,
    this.onRecrop,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      key: const Key('inform_photo_preview_box'),
      alignment: Alignment.centerLeft,
      child: PhotoThumbnailBadge(
        fileName: photo.fileName,
        path: photo.path,
        mimeType: photo.mimeType,
        removeButtonKey: const Key('inform_photo_remove_btn'),
        onRemove: onRemove,
        thumbnail: Image.memory(
          photo.bytes,
          width: PhotoThumbnailBadge.thumbSize,
          height: PhotoThumbnailBadge.thumbSize,
          fit: BoxFit.cover,
          gaplessPlayback: true,
        ),
      ),
    );
  }
}

class InformVoicePreviewBox extends StatefulWidget {
  final String duration, voiceData, voiceMimeType;
  final IncidentAudioPlayerService? audioPlayer;
  final VoidCallback onRemove;

  const InformVoicePreviewBox({
    super.key, required this.duration, required this.voiceData,
    this.voiceMimeType = 'audio/webm', this.audioPlayer, required this.onRemove,
  });

  @override
  State<InformVoicePreviewBox> createState() => _InformVoicePreviewBoxState();
}

class _InformVoicePreviewBoxState extends State<InformVoicePreviewBox> {
  IncidentAudioPlayerService? _ownedPlayer;

  IncidentAudioPlayerService get _player => widget.audioPlayer ?? (_ownedPlayer ??= IncidentAudioPlayerService());

  @override
  void dispose() {
    if (_ownedPlayer != null) {
      unawaited(_ownedPlayer!.stop());
      _ownedPlayer!.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cleanMime = widget.voiceMimeType.trim().isEmpty ? 'audio/webm' : widget.voiceMimeType.trim();
    return Padding(
      key: const Key('inform_voice_preview_box'),
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Expanded(
            child: VoiceNotePlayerTile(
              voiceId: 'draft-voice-${widget.duration}-${widget.voiceData.length}',
              voiceUrl: 'data:$cleanMime;base64,${widget.voiceData}',
              voiceDuration: widget.duration,
              audioPlayer: _player,
              lightSurface: true,
              widthFactor: 1.0,
            ),
          ),
          Semantics(
            button: true,
            label: 'Hapus voice note',
            child: InkWell(
              key: const Key('inform_voice_remove_btn'),
              onTap: () { unawaited(_player.stop()); widget.onRemove(); },
              borderRadius: BorderRadius.circular(22),
              child: const SizedBox(
                width: 44,
                height: 44,
                child: Align(
                  alignment: Alignment(-0.4, 0),
                  child: Icon(Icons.close_rounded, size: 18, color: Colors.black87),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
