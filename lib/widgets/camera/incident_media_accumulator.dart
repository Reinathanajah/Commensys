import 'package:flutter/foundation.dart';

import '../../services/media/media_capture_types.dart';

/// Tracks up to 5 photo/video captures per event within the 10 MB cumulative budget.
class IncidentMediaAccumulator extends ChangeNotifier {
  final List<CapturedPhoto> _items = <CapturedPhoto>[];
  String? _quotaError;

  List<CapturedPhoto> get items => List<CapturedPhoto>.unmodifiable(_items);
  String? get quotaError => _quotaError;
  int get count => _items.length;
  bool get isEmpty => _items.isEmpty;
  bool get isFull => _items.length >= kMaxIncidentMediaFiles;

  int get totalBytes => _items.fold<int>(0, (sum, item) => sum + item.sizeBytes);
  int get remainingBytes => (kMaxIncidentMediaTotalBytes - totalBytes).clamp(0, kMaxIncidentMediaTotalBytes);

  CapturedPhoto? get primaryPhoto {
    for (final item in _items) {
      if (!item.isVideo) return item;
    }
    return null;
  }

  CapturedPhoto? get primaryVideo {
    for (final item in _items) {
      if (item.isVideo) return item;
    }
    return null;
  }

  String get quotaSummary {
    final mb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
    return '$count/$kMaxIncidentMediaFiles file \u00b7 $mb/10 MB';
  }

  String? validateCandidate(CapturedPhoto item) {
    if (_items.length >= kMaxIncidentMediaFiles) {
      return 'Batas maksimal $kMaxIncidentMediaFiles file media per laporan sudah tercapai.';
    }
    if (totalBytes + item.sizeBytes > kMaxIncidentMediaTotalBytes) {
      return 'Total ukuran media melebihi batas akumulasi 10 MB.';
    }
    return null;
  }

  String? canStartNextCapture() {
    if (_items.length >= kMaxIncidentMediaFiles) {
      return 'Batas maksimal $kMaxIncidentMediaFiles file media per laporan sudah tercapai.';
    }
    if (remainingBytes <= 0) {
      return 'Batas akumulasi upload 10 MB sudah penuh.';
    }
    return null;
  }

  bool tryAdd(CapturedPhoto item) {
    final err = validateCandidate(item);
    if (err != null) {
      _quotaError = err;
      notifyListeners();
      return false;
    }
    _quotaError = null;
    _items.add(item);
    notifyListeners();
    return true;
  }

  void replaceSingleOrAppend(CapturedPhoto? item) {
    _quotaError = null;
    _items.clear();
    if (item != null) _items.add(item);
    notifyListeners();
  }

  void removeAt(int index) {
    if (index < 0 || index >= _items.length) return;
    _items.removeAt(index);
    _quotaError = null;
    notifyListeners();
  }

  void updateAt(int index, CapturedPhoto updated) {
    if (index < 0 || index >= _items.length) return;
    final othersBytes = totalBytes - _items[index].sizeBytes;
    if (othersBytes + updated.sizeBytes > kMaxIncidentMediaTotalBytes) {
      _quotaError = 'Total ukuran media melebihi batas akumulasi 10 MB.';
      notifyListeners();
      return;
    }
    _quotaError = null;
    _items[index] = updated;
    notifyListeners();
  }

  void clear() {
    _quotaError = null;
    if (_items.isEmpty) return;
    _items.clear();
    notifyListeners();
  }
}
