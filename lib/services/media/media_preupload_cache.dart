import 'dart:async';

import '../api/api_http_exception.dart';
import '../api_client.dart';
import '../app_error_logger.dart';
import 'media_capture_types.dart';

/// Eagerly pre-uploads attached photos/videos and voice notes while the user fills
/// Form Laporan, reducing final submit latency to lightweight URL references.
class MediaPreuploadCache {
  static final RegExp _validUrlPattern = RegExp(r'^/api/media/[a-f0-9]{32}$');

  final Map<String, Future<String?>> _tasks = <String, Future<String?>>{};
  final Map<String, String> _resolved = <String, String>{};

  static String photoKey(CapturedPhoto item) =>
      '${item.isVideo ? 'video' : 'photo'}|${item.mimeType}|${item.rotationDegrees}|${item.trimStartSeconds}|${item.trimEndSeconds}|${item.base64Data.length}|${item.base64Data.hashCode}';

  static String voiceKey(String dataB64, String mimeType) =>
      'voice|$mimeType|${dataB64.length}|${dataB64.hashCode}';

  String? peekResolvedUrl(CapturedPhoto item) => _resolved[photoKey(item)];

  void warmPhoto(ApiClient api, CapturedPhoto? photo, String? authorizationHeader) => warmMedia(api, photo, authorizationHeader);

  void warmMedia(ApiClient api, CapturedPhoto? item, String? authorizationHeader) {
    if (item == null || item.base64Data.isEmpty) return;
    _warm(
      key: photoKey(item), api: api, kind: item.isVideo ? 'video' : 'photo', dataBase64: item.base64Data,
      mimeType: item.mimeType, authorizationHeader: authorizationHeader, item: item,
    );
  }

  void warmVoice(ApiClient api, String? dataB64, String? mimeType, String? authorizationHeader) {
    final cleanData = dataB64?.trim() ?? '';
    if (cleanData.isEmpty) return;
    final mime = (mimeType ?? '').trim().isEmpty ? 'audio/webm' : mimeType!.trim();
    _warm(key: voiceKey(cleanData, mime), api: api, kind: 'audio', dataBase64: cleanData, mimeType: mime, authorizationHeader: authorizationHeader);
  }

  void _warm({
    required String key, required ApiClient api, required String kind,
    required String dataBase64, required String mimeType, required String? authorizationHeader, CapturedPhoto? item,
  }) {
    final auth = authorizationHeader?.trim() ?? '';
    if (auth.isEmpty || _resolved.containsKey(key) || _tasks.containsKey(key)) return;
    _tasks[key] = _executeUpload(key, api, kind, dataBase64, mimeType, auth, item: item);
  }

  Future<String?> _executeUpload(
    String key, ApiClient api, String kind, String dataBase64, String mimeType, String auth, {CapturedPhoto? item}
  ) async {
    try {
      final resp = (item != null && item.isVideo && item.bytes.length > 512 * 1024)
          ? await api.uploadMediaRaw(
              kind: 'video', bytes: item.bytes, mimeType: mimeType, fileName: item.fileName,
              trimStartS: item.trimStartSeconds, trimEndS: item.trimEndSeconds,
              rotationDeg: item.rotationDegrees, durationS: item.durationSeconds, authorizationHeader: auth,
            )
          : await api.uploadMedia(
              kind: kind, dataBase64: dataBase64, mimeType: mimeType, fileName: item?.fileName,
              trimStartS: item?.trimStartSeconds, trimEndS: item?.trimEndSeconds,
              rotationDeg: item?.rotationDegrees, durationS: item?.durationSeconds, authorizationHeader: auth,
            );
      final url = (resp['url'] as String?)?.trim() ?? '';
      if (_validUrlPattern.hasMatch(url)) {
        _resolved[key] = url;
        return url;
      }
      return null;
    } on ApiHttpException catch (err, st) {
      recordHandledError('media.preupload', err, st);
      return null;
    } on Exception catch (err, st) {
      recordHandledError('media.preupload', err, st);
      return null;
    } finally {
      unawaited(_tasks.remove(key));
    }
  }

  Future<String?> awaitKey(String? key, {Duration budget = const Duration(milliseconds: 1200)}) async {
    if (key == null) return null;
    final ready = _resolved[key];
    if (ready != null) return ready;
    final pending = _tasks[key];
    if (pending == null) return null;
    try {
      return await pending.timeout(budget, onTimeout: () => _resolved[key]);
    } on ApiHttpException catch (err) {
      ignoreExpectedCleanup('media.preupload_await', err);
      return null;
    } on Exception catch (err, st) {
      recordHandledError('media.preupload_await', err, st);
      return null;
    }
  }

  Future<({String? photoUrl, String? voiceUrl})> awaitReadyUrls({
    CapturedPhoto? photo, String? voiceData, String? voiceMimeType,
  }) async {
    final pKey = photo == null ? null : photoKey(photo);
    final vClean = voiceData?.trim() ?? '';
    final vMime = (voiceMimeType ?? '').trim().isEmpty ? 'audio/webm' : voiceMimeType!.trim();
    final vKey = vClean.isEmpty ? null : voiceKey(vClean, vMime);
    final res = await Future.wait([awaitKey(pKey), awaitKey(vKey)]);
    return (photoUrl: res[0], voiceUrl: res[1]);
  }
}
