import 'package:flutter/material.dart';

import '../../services/media/media_capture_types.dart';
import '../sos/drawer/photo_thumbnail_badge.dart';
import 'incident_media_accumulator.dart';
import 'kalceria_video_trimmer_bar.dart';

/// Multi-media attachment strip (up to 5 photos/videos, 10 MB cumulative).
class IncidentMediaStrip extends StatelessWidget {
  final List<CapturedPhoto> items;
  final IncidentMediaAccumulator? accumulator;
  final String? errorText;
  final ValueChanged<int> onRemoveAt;
  final ValueChanged<int>? onTapPhotoItem;
  final ValueChanged<int>? onTapVideoItem;

  const IncidentMediaStrip({
    super.key,
    required this.items,
    this.accumulator,
    this.errorText,
    required this.onRemoveAt,
    this.onTapPhotoItem,
    this.onTapVideoItem,
  });

  @override
  Widget build(BuildContext context) {
    final acc = accumulator;
    final totalBytes = acc?.totalBytes ?? items.fold<int>(0, (s, e) => s + e.sizeBytes);
    final mb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
    final hasError = errorText?.isNotEmpty == true;
    final isLimitReached = totalBytes >= kMaxIncidentMediaTotalBytes || (double.tryParse(mb) ?? 0) >= 10.0;
    final isAlert = hasError || isLimitReached;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (items.isNotEmpty)
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (var i = 0; i < items.length; i++) _buildItemBadge(items[i], i),
            ],
          ),
        if (items.isNotEmpty || hasError) ...[
          const SizedBox(height: 8),
          Text(
            hasError ? errorText! : '$mb/10 MB',
            key: const Key('incident_media_quota_label'),
            style: TextStyle(
              fontFamily: 'Arial',
              color: isAlert ? const Color(0xFFDC2626) : const Color(0xFF475569),
              fontSize: 14.5,
              fontWeight: isAlert ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildItemBadge(CapturedPhoto item, int index) {
    final removeKey = index == 0 ? const Key('inform_photo_remove_btn') : Key('inform_media_remove_btn_$index');
    if (!item.isVideo) {
      return GestureDetector(
        key: Key('incident_photo_thumb_tap_$index'),
        onTap: onTapPhotoItem == null ? null : () => onTapPhotoItem!(index),
        child: PhotoThumbnailBadge(
          fileName: item.fileName,
          path: item.path,
          mimeType: item.mimeType,
          removeButtonKey: removeKey,
          onRemove: () => onRemoveAt(index),
          thumbnail: item.bytes.isNotEmpty
              ? Image.memory(
                  item.bytes,
                  width: PhotoThumbnailBadge.thumbSize,
                  height: PhotoThumbnailBadge.thumbSize,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => _placeholderTile(Icons.photo_rounded),
                )
              : _placeholderTile(Icons.photo_rounded),
        ),
      );
    }

    final durLabel = formatMediaDuration(item.durationSeconds);
    final thumbBytes = item.thumbnailBytes;
    return GestureDetector(
      onTap: onTapVideoItem == null ? null : () => onTapVideoItem!(index),
      child: PhotoThumbnailBadge(
        fileName: item.fileName,
        path: item.path,
        mimeType: item.mimeType,
        removeButtonKey: removeKey,
        onRemove: () => onRemoveAt(index),
        thumbnail: SizedBox(
          width: PhotoThumbnailBadge.thumbSize,
          height: PhotoThumbnailBadge.thumbSize,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (thumbBytes != null && thumbBytes.isNotEmpty)
                Image.memory(
                  thumbBytes,
                  key: Key('incident_video_thumb_img_$index'),
                  width: PhotoThumbnailBadge.thumbSize,
                  height: PhotoThumbnailBadge.thumbSize,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => _placeholderTile(Icons.videocam_rounded),
                )
              else
                Container(color: const Color(0xFF0F172A)),
              Container(color: const Color(0x38000000)),
              const Center(child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 32)),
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
                        durLabel,
                        key: Key('incident_video_dur_text_$index'),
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
            ],
          ),
        ),
      ),
    );
  }

  Widget _placeholderTile(IconData icon) => Container(
    width: PhotoThumbnailBadge.thumbSize,
    height: PhotoThumbnailBadge.thumbSize,
    color: const Color(0xFF0F172A),
    child: Center(child: Icon(icon, color: Colors.white70, size: 28)),
  );
}
