import 'package:flutter/material.dart';

import '../../services/app_error_logger.dart';
import '../../services/media_capture_service.dart';
import '../camera/incident_media_accumulator.dart';
import '../camera/kalceria_video_trimmer_bar.dart';
import '../receipt/evidence_video_modal.dart';
import 'sos_drawer_category_grid.dart';
import 'sos_drawer_fields.dart';
import 'sos_drawer_header.dart';
import 'sos_drawer_media_section.dart';

/// Commensys Light Civic Incident Report Form Drawer.
class SosFormDrawer extends StatelessWidget {
  final TextEditingController titleController, narrativeController;
  final String selectedCategory;
  final ValueChanged<String> onCategoryChanged;
  final String? photoPath, photoData, attachedVoiceDuration;
  final List<CapturedPhoto> mediaItems;
  final IncidentMediaAccumulator? mediaAccumulator;
  final ValueChanged<String?> onPhotoPicked;
  final ValueChanged<CapturedPhoto?>? onCapturedPhoto;
  final bool Function(CapturedPhoto item)? onAddMedia;
  final ValueChanged<int>? onRemoveMediaAt;
  final void Function(int index, CapturedPhoto item)? onUpdateMediaAt;
  final VoidCallback onPhotoRemoved, onVoiceReportTap, onSubmit;
  final VoidCallback? onVoiceRemoved, onSwitchToCommunity;
  final bool isSubmitting;
  final MediaCaptureService? mediaService;

  const SosFormDrawer({
    super.key, required this.titleController, required this.narrativeController, required this.selectedCategory,
    required this.onCategoryChanged, required this.photoPath, required this.photoData, required this.onPhotoPicked,
    this.onCapturedPhoto, this.mediaItems = const [], this.mediaAccumulator, this.onAddMedia, this.onRemoveMediaAt,
    this.onUpdateMediaAt, required this.onPhotoRemoved, required this.onVoiceReportTap, this.attachedVoiceDuration,
    this.onVoiceRemoved, required this.onSubmit, this.isSubmitting = false, this.mediaService, this.onSwitchToCommunity,
  });

  Future<void> _captureMedia(BuildContext context) async {
    final quotaErr = mediaAccumulator?.canStartNextCapture();
    if (quotaErr != null) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(quotaErr))); return; }
    final service = mediaService ?? MediaCaptureService();
    try {
      final cap = await service.captureMediaWithCamera(context, allowVideo: true);
      if (cap == null || !context.mounted) return;
      if (onAddMedia != null) { onAddMedia!(cap); }
      else if (onCapturedPhoto != null) { onCapturedPhoto!(cap); }
      else { onPhotoPicked(cap.path); }
    } on MediaCaptureException catch (e) {
      recordHandledError('SosFormMedia', e);
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } on Exception catch (e) {
      recordHandledError('SosFormMedia', e);
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _previewVideoAt(BuildContext context, int index) async {
    if (index < 0 || index >= mediaItems.length || !mediaItems[index].isVideo) return;
    final current = mediaItems[index];
    await showEvidenceVideoModal(
      context,
      videoUrl: current.path,
      title: current.fileName ?? 'Video Terlampir',
      durationLabel: formatMediaDuration(current.durationSeconds),
      capturedVideo: current,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFFFFFFF), borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFD0D7DE), width: 1.5),
        boxShadow: const [BoxShadow(color: Color(0x1F0F172A), blurRadius: 10, offset: Offset(0, 4))],
      ),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SosDrawerHeader(onSwitchToCommunity: onSwitchToCommunity, onVoiceReportTap: onVoiceReportTap),
            const SizedBox(height: 10),
            SosDrawerTextField(label: 'Judul Kejadian', controller: titleController, hintText: 'Contoh: Korsleting panel listrik atau pohon patah'),
            const SizedBox(height: 8),
            SosDrawerCategoryGrid(selectedCategory: selectedCategory, onCategoryChanged: onCategoryChanged),
            const SizedBox(height: 8),
            SosDrawerTextField(label: 'Narasi Deskriptif', controller: narrativeController, hintText: 'Deskripsikan situasi visual dan lokasi sedetil mungkin...', maxLines: 2, verticalPadding: 6),
            const SizedBox(height: 8),
            SosDrawerMediaSection(
              photoPath: photoPath, photoData: photoData, mediaItems: mediaItems, accumulator: mediaAccumulator,
              onPickPhoto: () => _captureMedia(context), onPhotoRemoved: onPhotoRemoved,
              onRemoveMediaAt: onRemoveMediaAt, onTapVideoItem: (i) => _previewVideoAt(context, i),
              attachedVoiceDuration: attachedVoiceDuration, onVoiceRemoved: onVoiceRemoved,
            ),
            const SizedBox(height: 12),
            SosDrawerSubmitButton(isSubmitting: isSubmitting, onSubmit: onSubmit),
          ],
        ),
      ),
    );
  }
}
