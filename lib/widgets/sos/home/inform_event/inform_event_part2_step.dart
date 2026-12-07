import 'package:flutter/material.dart';
import 'package:record/record.dart';

import '../../../../theme/app_tokens.dart';
import '../../../camera/incident_media_strip.dart';
import '../../../profile/civic_profile_input_decoration.dart';
import 'inform_event_buffer_controller.dart';
import 'inform_event_part1_tiles.dart';
import 'inform_event_submit_helper.dart';
import 'inform_location_autocomplete.dart';
import 'inform_media_preview_boxes.dart';

/// Part 2 (Horizontal two-column split on wide viewports, responsive stack on narrow phones).
class InformEventPart2Step extends StatelessWidget {
  final InformEventBufferController controller;
  final dynamic mediaService;
  final AudioRecorder? voiceRecorder;

  const InformEventPart2Step({super.key, required this.controller, this.mediaService, this.voiceRecorder});

  @override
  Widget build(BuildContext context) {
    final fieldsPane = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Judul Singkat Kejadian', style: TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 12, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        TextField(
          key: const Key('inform_event_title_input'),
          controller: controller.titleController,
          textInputAction: TextInputAction.next,
          onChanged: (_) => controller.clearErrorOnEdit(),
          style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 13),
          decoration: civicProfileInputDecoration('Contoh: Korban terjatuh atau korsleting listrik'),
        ),
        const SizedBox(height: 10),
        const Text('Deskripsi', style: TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 12, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        TextField(
          key: const Key('inform_event_desc_input'),
          controller: controller.descController,
          minLines: 2,
          maxLines: 3,
          onChanged: (_) => controller.clearErrorOnEdit(),
          style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 13),
          decoration: civicProfileInputDecoration('Jelaskan situasi visual serta kebutuhan bantuan...'),
        ),
      ],
    );

    final contextPane = ListenableBuilder(
      listenable: controller,
      builder: (_, __) {
        final emergency = controller.isEmergencySos;
        final locationBusy = controller.isBusyLocation || controller.isSubmitting;
        final hasMedia = controller.mediaItems.isNotEmpty;
        final hasVoice = (controller.voiceData ?? '').isNotEmpty;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Lokasi', style: TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 12, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            InformLocationAutocomplete(controller: controller),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: InformCategoryTile(tileKey: const Key('inform_loc_gps_btn'), label: 'Auto', icon: Icons.near_me_rounded, selected: controller.confirmed && controller.locSource == 'gps', emergency: emergency, centerContent: true, onTap: locationBusy ? null : () => controller.acquireGpsLocation(context))),
              const SizedBox(width: 8),
              Expanded(child: InformCategoryTile(tileKey: const Key('inform_loc_manual_btn'), label: 'Manual', icon: Icons.place_rounded, selected: controller.confirmed && controller.locSource == 'manual', emergency: emergency, centerContent: true, onTap: locationBusy ? null : () => controller.pickManualLocation(context))),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Semantics(button: true, label: hasMedia ? 'Kamera (${controller.media.count}/5 media siap)' : 'Kamera', child: InformCategoryTile(tileKey: const Key('inform_photo_btn'), label: 'Kamera', icon: Icons.photo_camera_rounded, selected: hasMedia, emergency: emergency, centerContent: true, onTap: () => pickInformFormPhoto(context, controller, mediaService)))),
              const SizedBox(width: 8),
              Expanded(child: Semantics(button: true, label: hasVoice ? 'Suara siap (${controller.voiceDuration ?? '00:01'}), ketuk untuk rekam ulang' : 'Suara', child: InformCategoryTile(tileKey: const Key('inform_voice_btn'), label: 'Suara', icon: Icons.mic_rounded, selected: hasVoice, emergency: emergency, centerContent: true, onTap: () => openInformFormVoiceRecorder(context, controller, recorder: voiceRecorder)))),
            ]),
            if (controller.mediaItems.isNotEmpty || controller.media.quotaError != null) ...[
              const SizedBox(height: 10),
              KeyedSubtree(
                key: const Key('inform_photo_preview_box'),
                child: IncidentMediaStrip(
                  items: controller.mediaItems,
                  accumulator: controller.media,
                  errorText: controller.media.quotaError,
                  onRemoveAt: controller.removeMediaAt,
                  onTapPhotoItem: (idx) => previewInformFormPhotoAt(context, controller, idx),
                  onTapVideoItem: (idx) => previewInformFormVideoAt(context, controller, idx),
                ),
              ),
            ],
            if (hasVoice) ...[
              const SizedBox(height: 10),
              InformVoicePreviewBox(
                duration: controller.voiceDuration ?? '00:01',
                voiceData: controller.voiceData!,
                voiceMimeType: controller.voiceMimeType ?? 'audio/webm',
                audioPlayer: controller.homeController?.audioPlayer,
                onRemove: () => controller.setVoice(),
              ),
            ],
          ],
        );
      },
    );

    return KeyedSubtree(
      key: const ValueKey('inform_event_step_1'),
      child: LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth >= 500
            ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 6, child: fieldsPane), const SizedBox(width: 14), Expanded(flex: 5, child: contextPane)])
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [fieldsPane, const SizedBox(height: 10), contextPane]),
      ),
    );
  }
}
