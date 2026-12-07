import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';

import '../../../services/app_error_logger.dart';
import '../../receipt/voice_note_waveform.dart';
import 'io/file_photo_preview.dart';
import 'photo_thumbnail_badge.dart';

class SosDrawerPhotoPreview extends StatefulWidget {
  final String photoPath;
  final String? photoData;
  final VoidCallback onPickPhoto, onPhotoRemoved;

  const SosDrawerPhotoPreview({
    super.key,
    required this.photoPath,
    required this.photoData,
    required this.onPickPhoto,
    required this.onPhotoRemoved,
  });

  @override
  State<SosDrawerPhotoPreview> createState() => _SosDrawerPhotoPreviewState();
}

class _SosDrawerPhotoPreviewState extends State<SosDrawerPhotoPreview> {
  Uint8List? _cachedBytes;
  String? _lastEncoded;

  @override
  void initState() {
    super.initState();
    _syncBytes();
  }

  @override
  void didUpdateWidget(covariant SosDrawerPhotoPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.photoData != _lastEncoded) _syncBytes();
  }

  void _syncBytes() {
    _lastEncoded = widget.photoData;
    final raw = widget.photoData;
    if (raw == null || raw.isEmpty) { _cachedBytes = null; return; }
    try { _cachedBytes = base64Decode(raw); } on FormatException catch (err) { ignoreExpectedCleanup('DrawerPhotoDecode', err); _cachedBytes = null; }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _cachedBytes;
    const sz = PhotoThumbnailBadge.thumbSize;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        PhotoThumbnailBadge(
          path: widget.photoPath,
          onRemove: widget.onPhotoRemoved,
          thumbnail: bytes != null ? Image.memory(bytes, width: sz, height: sz, fit: BoxFit.cover) : buildFilePhotoPreview(widget.photoPath),
        ),
        const SizedBox(width: 8),
        InkWell(
          onTap: widget.onPickPhoto,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            alignment: Alignment.center,
            child: const Text('Ambil Ulang', style: TextStyle(fontFamily: 'Arial', color: Color(0xFF1D4ED8), fontSize: 11.5, fontWeight: FontWeight.w700)),
          ),
        ),
      ],
    );
  }
}

class SosDrawerVoiceBanner extends StatelessWidget {
  final String duration;
  final VoidCallback? onVoiceRemoved;

  const SosDrawerVoiceBanner({super.key, required this.duration, this.onVoiceRemoved});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: VoiceNoteWaveformRow(
            voiceId: 'drawer-$duration',
            isPlaying: false,
            label: duration,
            lightSurface: true,
            onTap: () {},
          ),
        ),
        if (onVoiceRemoved != null)
          IconButton(
            onPressed: onVoiceRemoved,
            tooltip: 'Hapus voice note',
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            icon: const Icon(Icons.close, size: 16, color: Colors.black87),
          ),
      ],
    );
  }
}
