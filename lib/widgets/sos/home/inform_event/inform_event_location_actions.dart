part of 'inform_event_buffer_controller.dart';

const _maxGpsAccuracyM = 50;

bool _usableGpsAccuracy(double? accuracy) =>
    accuracy != null && accuracy >= 0 && accuracy <= _maxGpsAccuracyM;

extension InformEventLocationActions on InformEventBufferController {
  Future<void> acquireGpsLocation(BuildContext context) async {
    if (isBusyLocation || isSubmitting) return;
    _setLocationBusy(gps: true);
    setError(null);
    final previousSelection = _locSeq;
    try {
      final live = liveLocation;
      final gpsPoint = await live?.acquireInitialPosition(
        requestPermission: true,
        forceGps: true,
      );
      if (!context.mounted ||
          !_locationRouteIsActive(context) ||
          previousSelection != _locSeq) {
        return;
      }
      final gpsAccuracy = live?.accuracyM;
      if (gpsPoint == null ||
          live?.locationSource != 'gps' ||
          !_usableGpsAccuracy(gpsAccuracy)) {
        _clearUnusableGps();
        setError(
          gpsPoint != null &&
                  gpsAccuracy != null &&
                  gpsAccuracy > _maxGpsAccuracyM
              ? 'Akurasi GPS lebih buruk dari 50 meter. Pilih pin di peta.'
              : 'Lokasi GPS belum tersedia. Pilih pin di peta.',
        );
        await _openLocationPicker(context, initialCenter: gpsPoint);
        return;
      }

      _searchDebounce?.cancel();
      isSearchingLocation = false;
      point = gpsPoint;
      locSource = 'gps';
      accuracy = gpsAccuracy;
      confirmed = true;
      _applyResolvedPlace(
        resolveOfflineIndonesianPlace(gpsPoint.latitude, gpsPoint.longitude),
      );
      final seq = ++_locSeq;
      final place = await resolveCoordinatesToPlace(
        api,
        gpsPoint,
        authorizationHeader: authSession?.currentSession?.authorizationHeader,
      );
      if (!_disposed && seq == _locSeq) _applyResolvedPlace(place);
    } finally {
      _setLocationBusy();
    }
  }

  Future<void> pickManualLocation(BuildContext context) async {
    if (isBusyLocation || isSubmitting || !_locationRouteIsActive(context)) {
      return;
    }
    try {
      await _openLocationPicker(context);
    } finally {
      _setLocationBusy();
    }
  }

  Future<bool> prepareLocationForSubmit(BuildContext context) async {
    if (!context.mounted || !_locationRouteIsActive(context)) return false;
    final live = liveLocation;
    if (confirmed && point != null) {
      if (locSource == 'manual' || live == null) return true;
      _setLocationBusy(gps: true);
      final previousSelection = _locSeq;
      LocationAccess? access;
      try {
        access = await live.locationService.checkAccess();
      } on Exception catch (error) {
        recordHandledError('ReportLocationAccess', error);
      } finally {
        _setLocationBusy();
      }
      if (!context.mounted ||
          !_locationRouteIsActive(context) ||
          previousSelection != _locSeq) {
        return false;
      }
      if (access == LocationAccess.ready) return true;
      _clearUnusableGps();
    }
    setError('Pilih pin lokasi kejadian.');
    await pickManualLocation(context);
    return false;
  }

  Future<void> _openLocationPicker(
    BuildContext context, {
    LatLng? initialCenter,
  }) async {
    _setLocationBusy(picker: true);
    final picked = await pickVerifiedLocationOnMap(
      context,
      initialCenter: initialCenter ?? point ?? liveLocation?.currentPoint,
      api: api,
      authorizationHeader: authSession?.currentSession?.authorizationHeader,
    );
    if (!_disposed && picked != null) selectLocationSuggestion(picked);
  }

  bool _locationRouteIsActive(BuildContext context) =>
      !_disposed && step == 1 && ModalRoute.isCurrentOf(context) == true;

  void _clearUnusableGps() {
    if (!confirmed || locSource == 'manual') return;
    point = null;
    accuracy = null;
    confirmed = false;
    isLocationVerified = false;
    locationToken = null;
    if (!hasTouchedLocation) {
      locationName = null;
      locationController.clear();
    }
  }
}
