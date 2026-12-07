import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../../../models/incident.dart';
import '../../../../screens/sos/sos_screen_controller.dart';
import '../../../../services/api_client.dart';
import '../../../../services/app_error_logger.dart';
import '../../../../services/auth_session_service.dart';
import '../../../../services/live_location_controller.dart';
import '../../../../services/location_service.dart';
import '../../../../services/media/media_preupload_cache.dart';
import '../../../../services/media_capture_service.dart';
import '../../../../services/reporter_coherence_controller.dart';
import '../../../camera/incident_media_accumulator.dart';
import '../../../map/location_picker.dart';
import '../../../map/resolved_location_helper.dart';
import 'inform_event_submit_helper.dart';

part 'inform_event_location_actions.dart';

/// Buffer modal state machine uniting Kalceria verified location autocomplete & Commensys pipeline.
class InformEventBufferController extends ChangeNotifier {
  final SosScreenController? homeController;
  final ApiClient api;
  final AuthSessionService? authSession;
  final LiveLocationController? liveLocation;
  final ReporterCoherenceController? coherence;
  final TextEditingController titleController = TextEditingController(), descController = TextEditingController(), locationController = TextEditingController();
  int step, _locSeq = 0;
  String? selectedCategory, voiceDuration, voiceData, voiceMimeType, errorMessage, locationName, locationToken;
  bool isEmergencySos, confirmed = false, isLocationVerified = false, isSubmitting = false;
  bool _acquiringGps = false, _pickerOpen = false;
  bool isSearchingLocation = false, isLocationDropdownOpen = false, hasTouchedLocation = false, _disposed = false;
  LatLng? point;
  String locSource = 'gps';
  double? accuracy;
  final IncidentMediaAccumulator media = IncidentMediaAccumulator();
  final MediaPreuploadCache preupload = MediaPreuploadCache();
  List<ResolvedGeoPlace> locationSuggestions = const [];
  Timer? _searchDebounce;

  List<CapturedPhoto> get mediaItems => media.items;
  CapturedPhoto? get capturedPhoto => media.primaryPhoto ?? media.items.firstOrNull;
  bool get isBusyLocation => _acquiringGps || _pickerOpen;
  bool get isLookingUpLocation => !_pickerOpen && (_acquiringGps || isSearchingLocation);

  InformEventBufferController({
    this.homeController, ApiClient? api, AuthSessionService? authSession, LiveLocationController? liveLocation,
    ReporterCoherenceController? coherence, bool initialEmergencySos = false,
    String? initialCategory, String? initialTitle, int initialStep = 0,
  })  : assert(homeController != null || api != null),
        api = api ?? homeController!.api, authSession = authSession ?? homeController?.authSession,
        liveLocation = liveLocation ?? homeController?.liveLocation, coherence = coherence ?? homeController?.coherence,
        isEmergencySos = initialEmergencySos, selectedCategory = initialCategory, step = initialStep.clamp(0, 1).toInt() {
    if (initialTitle != null && initialTitle.isNotEmpty) { titleController.text = initialTitle; }
    else if (initialCategory != null && initialCategory.isNotEmpty) { titleController.text = 'Kejadian $initialCategory'; }
    final live = this.liveLocation;
    if (live?.currentPoint != null &&
        (live!.locationSource == 'manual' ||
            live.locationSource == 'gps' && _usableGpsAccuracy(live.accuracyM))) {
      point = live.currentPoint; locSource = live.locationSource;
      accuracy = live.accuracyM; confirmed = true;
      _applyResolvedPlace(resolveOfflineIndonesianPlace(point!.latitude, point!.longitude), preferredName: live.locationName, notify: false);
    }
  }

  void _applyResolvedPlace(ResolvedGeoPlace place, {String? preferredName, bool notify = true}) {
    final cleanPref = (preferredName != null && !isRawCoordOrSeedLocation(preferredName)) ? preferredName.trim() : null;
    final resolvedText = cleanPref ?? place.formatted;
    locationName = resolvedText; locationToken = place.selectionToken.isNotEmpty ? place.selectionToken : null;
    locationController.text = resolvedText; isLocationVerified = true; hasTouchedLocation = false;
    locationSuggestions = const []; isLocationDropdownOpen = false;
    if (notify && !_disposed) notifyListeners();
  }

  void setError(String? msg) { errorMessage = msg; if (!_disposed) notifyListeners(); }
  void setSubmitting(bool v) { isSubmitting = v; if (!_disposed) notifyListeners(); }
  void clearErrorOnEdit() { if (errorMessage != null) setError(null); }
  void selectCategory(String cat) { selectedCategory = cat; errorMessage = null; if (titleController.text.trim().isEmpty) titleController.text = 'Kejadian $cat'; notifyListeners(); }
  void setEmergencySos(bool emergency) { isEmergencySos = emergency; errorMessage = null; notifyListeners(); }
  void nextStep() { if (selectedCategory == null || selectedCategory!.isEmpty) { setError('Pilih kategori kejadian terlebih dahulu.'); return; } setError(null); step = 1; notifyListeners(); }
  void previousStep() { if (!isSubmitting && step > 0) { step = 0; setError(null); } }
  void onLocationFieldFocused() { if (locationSuggestions.isNotEmpty && !isLocationDropdownOpen) { isLocationDropdownOpen = true; notifyListeners(); } }

  void onLocationQueryChanged(String nextVal) {
    final seq = ++_locSeq;
    hasTouchedLocation = true; isLocationVerified = false; locationToken = null; locationName = nextVal.trim();
    clearErrorOnEdit(); _searchDebounce?.cancel();
    final clean = nextVal.trim();
    if (clean.length < 2) { isSearchingLocation = false; locationSuggestions = const []; isLocationDropdownOpen = false; notifyListeners(); return; }
    isSearchingLocation = true; notifyListeners();
    _searchDebounce = Timer(const Duration(milliseconds: 180), () async {
      final results = await searchVerifiedLocations(api, clean, authorizationHeader: authSession?.currentSession?.authorizationHeader);
      if (_disposed || seq != _locSeq) return;
      isSearchingLocation = false; locationSuggestions = results; isLocationDropdownOpen = results.isNotEmpty; notifyListeners();
    });
  }

  void selectLocationSuggestion(ResolvedGeoPlace item) {
    ++_locSeq; _searchDebounce?.cancel(); isSearchingLocation = false; point = LatLng(item.latitude, item.longitude);
    locSource = 'manual'; accuracy = null; confirmed = true; errorMessage = null; _applyResolvedPlace(item);
  }

  void _setLocationBusy({bool gps = false, bool picker = false}) {
    if (_disposed) return;
    _acquiringGps = gps;
    _pickerOpen = picker;
    notifyListeners();
  }

  void setPhoto(CapturedPhoto? photo) { media.replaceSingleOrAppend(photo); if (photo != null) preupload.warmMedia(api, photo, authSession?.currentSession?.authorizationHeader); if (!_disposed) notifyListeners(); }
  bool addMedia(CapturedPhoto item) {
    if (!media.tryAdd(item)) { setError(media.quotaError); return false; }
    clearErrorOnEdit(); preupload.warmMedia(api, item, authSession?.currentSession?.authorizationHeader);
    if (!_disposed) notifyListeners();
    return true;
  }
  void updateMediaAt(int i, CapturedPhoto item) { media.updateAt(i, item); if (media.quotaError != null) { setError(media.quotaError); return; } preupload.warmMedia(api, item, authSession?.currentSession?.authorizationHeader); if (!_disposed) notifyListeners(); }
  void removeMediaAt(int i) { media.removeAt(i); if (!_disposed) notifyListeners(); }
  void setVoice({String? duration, String? data, String? mimeType}) {
    voiceDuration = duration; voiceData = data; voiceMimeType = mimeType;
    if ((data ?? '').isNotEmpty) preupload.warmVoice(api, data, mimeType, authSession?.currentSession?.authorizationHeader);
    if (!_disposed) notifyListeners();
  }

  Future<Incident?> submit({BuildContext? context}) =>
      submitInformEventBuffer(this, context: context);
  @override void dispose() { _disposed = true; _searchDebounce?.cancel(); media.dispose(); titleController.dispose(); descController.dispose(); locationController.dispose(); super.dispose(); }
}
