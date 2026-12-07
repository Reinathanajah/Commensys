import 'package:flutter/material.dart';

import '../../../services/media_capture_service.dart';
import '../../../widgets/sos/community_directory_panel.dart';
import '../../../widgets/sos/sos_form_drawer.dart';
import '../sos_directory_actions.dart';
import '../sos_screen_controller.dart';

/// Renders the optional secondary Homepage drawer (`form` or `community`).
/// The legacy BackupSelasa `SosTriggerDrawer` / `SosButton` is omitted on the Homepage
/// because `HomeInformEventBox` (`Inform an Event`) handles both regular and P1 SOS dispatches.
class SosActiveBottomDrawer extends StatelessWidget {
  final SosScreenController controller;
  final MediaCaptureService? mediaService;
  final VoidCallback onVoiceReportTap;

  const SosActiveBottomDrawer({
    super.key,
    required this.controller,
    required this.mediaService,
    required this.onVoiceReportTap,
  });

  @override
  Widget build(BuildContext context) {
    final mode = controller.reporterMode;
    if (mode == 'sos' || mode == 'countdown') {
      return const SizedBox.shrink();
    }
    if (mode == 'community') {
      return CommunityDirectoryPanel(
        members: controller.directoryMembers,
        isLoading: controller.isDirectoryLoading,
        errorMessage: controller.directoryError,
        currentUserId: controller.authSession?.currentSession?.userId,
        onRefresh: controller.loadDirectory,
        onFocusMember: (m) => focusMemberOnMap(controller.mapController, m),
        onSwitchToForm: () => controller.setMode('form'),
      );
    }
    return ListenableBuilder(
      listenable: controller.draft,
      builder: (context, _) => SosFormDrawer(
        titleController: controller.draft.titleController,
        narrativeController: controller.draft.narrativeController,
        selectedCategory: controller.draft.category,
        onCategoryChanged: controller.draft.setCategory,
        photoPath: controller.draft.photoPath,
        photoData: controller.draft.photoData,
        mediaItems: controller.draft.mediaItems,
        mediaAccumulator: controller.draft.media,
        mediaService: mediaService,
        onPhotoPicked: controller.draft.setPhotoPath,
        onCapturedPhoto: controller.draft.setCapturedPhoto,
        onAddMedia: controller.draft.addMedia,
        onRemoveMediaAt: controller.draft.removeMediaAt,
        onUpdateMediaAt: controller.draft.updateMediaAt,
        onPhotoRemoved: controller.draft.clearPhoto,
        onVoiceReportTap: onVoiceReportTap,
        attachedVoiceDuration: controller.draft.voiceDuration,
        onVoiceRemoved: controller.draft.clearVoice,
        isSubmitting: controller.draft.isSubmitting,
        onSubmit: controller.submitFormReport,
        onSwitchToCommunity: () => controller.setMode('community'),
      ),
    );
  }
}
