import 'package:flutter/material.dart';

import '../../screens/sos/sos_draft_controller.dart';
import '../../services/media/media_capture_types.dart';
import '../../theme/app_tokens.dart';
import '../camera/incident_media_accumulator.dart';
import 'drawer/sos_drawer_media_parts.dart';

class SosDrawerMediaSection extends StatelessWidget {
  final String? photoPath, photoData, attachedVoiceDuration;
  final List<CapturedPhoto> mediaItems;
  final IncidentMediaAccumulator? accumulator;
  final VoidCallback onPickPhoto, onPhotoRemoved;
  final ValueChanged<int>? onRemoveMediaAt, onTapVideoItem;
  final VoidCallback? onVoiceRemoved;

  const SosDrawerMediaSection({
    super.key, required this.photoPath, required this.photoData, required this.onPickPhoto, required this.onPhotoRemoved,
    this.mediaItems = const [], this.accumulator, this.onRemoveMediaAt, this.onTapVideoItem, this.attachedVoiceDuration, this.onVoiceRemoved,
  });

  @override
  Widget build(BuildContext context) {
    final canAddMore = (accumulator?.count ?? mediaItems.length) < kMaxIncidentMediaFiles;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Bukti Kejadian', style: TextStyle(color: Color(0xFF475569), fontSize: 11, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        if (mediaItems.isNotEmpty) ...[
          SosMultiMediaPreviewSection(items: mediaItems, accumulator: accumulator, onRemoveAt: onRemoveMediaAt ?? (_) => onPhotoRemoved(), onTapVideoItem: onTapVideoItem),
          if (canAddMore) const SizedBox(height: 8),
        ] else if (photoPath != null)
          SosDrawerPhotoPreview(photoPath: photoPath!, photoData: photoData, onPickPhoto: onPickPhoto, onPhotoRemoved: onPhotoRemoved),
        if ((mediaItems.isEmpty && photoPath == null) || (mediaItems.isNotEmpty && canAddMore))
          Semantics(
            button: true,
            label: 'Kamera',
            child: InkWell(
              key: const Key('sos_drawer_camera_btn'),
              onTap: onPickPhoto,
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(color: const Color(0xFFF6F8FA), borderRadius: BorderRadius.circular(12), border: Border.all(color: AppTokens.controlBorder)),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.camera_alt_outlined, size: 16, color: Color(0xFF0969DA)),
                      SizedBox(width: 8),
                      Text('Kamera', style: TextStyle(color: Color(0xFF1F2328), fontSize: 12, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (attachedVoiceDuration != null) ...[
          const SizedBox(height: 8),
          SosDrawerVoiceBanner(duration: attachedVoiceDuration!, onVoiceRemoved: onVoiceRemoved),
        ],
      ],
    );
  }
}
