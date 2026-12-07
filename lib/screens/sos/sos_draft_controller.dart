import 'package:flutter/material.dart';

import '../../../../services/media/media_capture_types.dart';
import '../../../../widgets/camera/incident_media_accumulator.dart';
import '../../../../widgets/camera/incident_media_strip.dart';

/// Draft attachment accumulator (5 files / 10 MB cumulative).
class SosDraftController extends ChangeNotifier {
  final TextEditingController titleController = TextEditingController();
  final TextEditingController narrativeController = TextEditingController();
  final IncidentMediaAccumulator media = IncidentMediaAccumulator();

  String category = 'Medis';
  String? photoPath, photoData, photoMimeType;
  CapturedPhoto? capturedPhoto;
  String? voiceData, voiceMimeType, voiceDuration;
  bool isSubmitting = false;

  List<CapturedPhoto> get mediaItems => media.items;
  void setCategory(String next) { category = next; notifyListeners(); }
  void setPhotoPath(String? path) { photoPath = path; notifyListeners(); }

  void _syncPrimaryFields() {
    final first = media.primaryPhoto ?? media.items.firstOrNull;
    capturedPhoto = first;
    photoPath = first?.path;
    photoData = first?.base64Data;
    photoMimeType = first?.mimeType;
  }

  void setCapturedPhoto(CapturedPhoto? photo) { media.replaceSingleOrAppend(photo); _syncPrimaryFields(); notifyListeners(); }
  bool addMedia(CapturedPhoto item) { final ok = media.tryAdd(item); if (ok) _syncPrimaryFields(); notifyListeners(); return ok; }
  void removeMediaAt(int i) { media.removeAt(i); _syncPrimaryFields(); notifyListeners(); }
  void updateMediaAt(int i, CapturedPhoto item) { media.updateAt(i, item); _syncPrimaryFields(); notifyListeners(); }
  void clearPhoto() => setCapturedPhoto(null);

  void setVoice({String? data, String? mimeType, String? duration}) {
    voiceData = data; voiceMimeType = mimeType; voiceDuration = duration; notifyListeners();
  }

  void clearVoice() => setVoice();
  void setSubmitting(bool value) { isSubmitting = value; notifyListeners(); }

  void resetAfterSubmit() {
    titleController.clear(); narrativeController.clear();
    media.clear(); _syncPrimaryFields();
    voiceData = null; voiceMimeType = null; voiceDuration = null; notifyListeners();
  }

  @override void dispose() { media.dispose(); titleController.dispose(); narrativeController.dispose(); super.dispose(); }
}

class SosMultiMediaPreviewSection extends StatelessWidget {
  final List<CapturedPhoto> items;
  final IncidentMediaAccumulator? accumulator;
  final ValueChanged<int> onRemoveAt;
  final ValueChanged<int>? onTapVideoItem;
  const SosMultiMediaPreviewSection({super.key, required this.items, this.accumulator, required this.onRemoveAt, this.onTapVideoItem});
  @override Widget build(BuildContext context) => IncidentMediaStrip(items: items, accumulator: accumulator, errorText: accumulator?.quotaError, onRemoveAt: onRemoveAt, onTapVideoItem: onTapVideoItem);
}
