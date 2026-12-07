import 'package:flutter/material.dart';

import '../../../services/media/photo_filename_formatter.dart';

/// Shared compact media thumbnail with neatly inset top-right remove badge and exact-width truncated filename.
class PhotoThumbnailBadge extends StatelessWidget {
  static const double thumbSize = 80.0;

  final Widget thumbnail;
  final String? fileName;
  final String path;
  final String mimeType;
  final VoidCallback onRemove;
  final Key? removeButtonKey;

  const PhotoThumbnailBadge({
    super.key,
    required this.thumbnail,
    this.fileName,
    required this.path,
    this.mimeType = 'image/png',
    required this.onRemove,
    this.removeButtonKey,
  });

  @override
  Widget build(BuildContext context) {
    const labelStyle = TextStyle(
      fontFamily: 'Arial',
      color: Color(0xFF0F172A),
      fontSize: 10.0,
      fontWeight: FontWeight.w400,
    );
    final rawName = resolvePhotoFileName(fileName: fileName, path: path, mimeType: mimeType);
    final displayName = fitMiddleTruncatedFileName(rawName, maxWidth: thumbSize, style: labelStyle);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: thumbSize,
          height: thumbSize,
          child: Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(width: thumbSize, height: thumbSize, child: thumbnail),
              ),
              Positioned(
                top: 2,
                right: 2,
                child: Semantics(
                  button: true,
                  label: 'Hapus media',
                  child: InkWell(
                    key: removeButtonKey,
                    onTap: onRemove,
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: const BoxDecoration(color: Color(0xCC0F172A), shape: BoxShape.circle),
                      child: const Icon(Icons.close_rounded, size: 14, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 5),
        SizedBox(
          width: thumbSize,
          child: Text(
            displayName,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.clip,
            style: labelStyle,
          ),
        ),
      ],
    );
  }
}
