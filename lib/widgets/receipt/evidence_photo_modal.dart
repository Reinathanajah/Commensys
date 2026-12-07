import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../services/media/avatar_crop_processor.dart';
import 'evidence_lightbox_frame.dart';

Future<void> showEvidencePhotoModal(
  BuildContext context, {
  required String photoUrl,
  required String title,
  String? authorizationHeader,
}) {
  return showFramelessMediaLightbox(
    context,
    barrierLabel: title.trim().isEmpty ? 'Lihat Foto' : title,
    closeButtonKey: const Key('evidence_photo_close_btn'),
    contentBuilder: (_, maxW, maxH) => _NaturalEvidencePhotoView(
      photoUrl: photoUrl,
      title: title,
      maxWidth: maxW,
      maxHeight: maxH,
      authorizationHeader: authorizationHeader,
    ),
  );
}

class _NaturalEvidencePhotoView extends StatefulWidget {
  final String photoUrl, title;
  final double maxWidth, maxHeight;
  final String? authorizationHeader;
  const _NaturalEvidencePhotoView({required this.photoUrl, required this.title, required this.maxWidth, required this.maxHeight, this.authorizationHeader});
  @override State<_NaturalEvidencePhotoView> createState() => _NaturalEvidencePhotoViewState();
}

class _NaturalEvidencePhotoViewState extends State<_NaturalEvidencePhotoView> {
  double? _aspectRatio;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  Uint8List? get _dataBytes => widget.photoUrl.startsWith('data:image/') ? decodeBase64AvatarUri(widget.photoUrl) : null;

  @override
  void initState() {
    super.initState();
    final bytes = _dataBytes;
    if (bytes != null) {
      unawaited(decodeImageDimensions(bytes).then((d) {
        if (mounted && d != null && d.height > 0) setState(() => _aspectRatio = d.width / d.height);
      }));
    } else {
      final headers = (widget.authorizationHeader?.trim().isNotEmpty == true) ? {'Authorization': widget.authorizationHeader!.trim()} : null;
      final provider = widget.photoUrl.startsWith('http') ? NetworkImage(widget.photoUrl, headers: headers) as ImageProvider : AssetImage(widget.photoUrl);
      final stream = provider.resolve(ImageConfiguration.empty);
      _stream = stream;
      _listener = ImageStreamListener((info, _) {
        final w = info.image.width, h = info.image.height;
        if (mounted && w > 0 && h > 0) setState(() => _aspectRatio = w / h);
      }, onError: (_, __) {});
      stream.addListener(_listener!);
    }
  }

  @override
  void dispose() {
    if (_stream != null && _listener != null) _stream!.removeListener(_listener!);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final headers = (widget.authorizationHeader?.trim().isNotEmpty == true) ? {'Authorization': widget.authorizationHeader!.trim()} : null;
    final bytes = _dataBytes;
    final img = widget.photoUrl.startsWith('http')
        ? Image.network(widget.photoUrl, headers: headers, fit: BoxFit.contain, filterQuality: FilterQuality.medium, gaplessPlayback: true,
            loadingBuilder: (_, child, prog) => prog == null ? child : const SizedBox(width: 120, height: 120, child: Center(child: CircularProgressIndicator(color: Colors.white70))),
            errorBuilder: (_, __, ___) => _brokenImageNotice())
        : (bytes != null
            ? Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, __, ___) => _brokenImageNotice())
            : Image.asset(widget.photoUrl, fit: BoxFit.contain, errorBuilder: (_, __, ___) => _brokenImageNotice()));

    final zoomed = ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: InteractiveViewer(minScale: 0.8, maxScale: 4.0, child: img),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: widget.maxWidth, maxHeight: widget.maxHeight),
      child: _aspectRatio != null && _aspectRatio! > 0
          ? AspectRatio(aspectRatio: _aspectRatio!, child: zoomed)
          : zoomed,
    );
  }
}

Widget _brokenImageNotice() => Container(
  padding: const EdgeInsets.all(24),
  decoration: BoxDecoration(color: const Color(0xCC0E131C), borderRadius: BorderRadius.circular(12)),
  child: const Column(mainAxisSize: MainAxisSize.min, children: [
    Icon(Icons.broken_image_outlined, color: Colors.white70, size: 40),
    SizedBox(height: 8),
    Text('Foto tidak dapat dimuat.', style: TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 12.5), textAlign: TextAlign.center),
  ]),
);
