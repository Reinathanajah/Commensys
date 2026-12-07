import '../../services/api/api_http_exception.dart';
import '../../services/api_client.dart';
import '../../services/app_error_logger.dart';
import '../../services/media/media_capture_types.dart';

Map<String, dynamic> _buildMediaDescriptor(CapturedPhoto item) => <String, dynamic>{
  'kind': item.isVideo ? 'video' : 'photo',
  'mime_type': item.mimeType,
  if (item.fileName != null && item.fileName!.isNotEmpty) 'file_name': item.fileName,
  'size_bytes': item.sizeBytes,
  if (item.durationSeconds != null) 'duration_s': item.durationSeconds,
  if (item.trimStartSeconds != null) 'trim_start_s': item.trimStartSeconds,
  if (item.trimEndSeconds != null) 'trim_end_s': item.trimEndSeconds,
  if (item.rotationDegrees % 360 != 0) 'rotation_deg': item.rotationDegrees % 360,
};

Map<String, dynamic> _withInlineBase64Fallback(Map<String, dynamic> descriptor, CapturedPhoto item) => {
  ...descriptor,
  if (item.base64Data.isNotEmpty) 'data_base64': item.base64Data,
};

Future<Map<String, dynamic>> _uploadViaBestEndpoint({
  required ApiClient api,
  required CapturedPhoto item,
  required String auth,
}) async {
  if (item.isVideo && item.bytes.length > 512 * 1024) {
    try {
      return await api.uploadMediaRaw(
        kind: 'video',
        bytes: item.bytes,
        mimeType: item.mimeType,
        fileName: item.fileName,
        trimStartS: item.trimStartSeconds,
        trimEndS: item.trimEndSeconds,
        rotationDeg: item.rotationDegrees,
        durationS: item.durationSeconds,
        authorizationHeader: auth,
      );
    } on ApiHttpException catch (e) {
      if (e.statusCode != 404 && e.statusCode != 405) rethrow;
    }
  }
  return api.uploadMedia(
    kind: item.isVideo ? 'video' : 'photo',
    dataBase64: item.base64Data,
    mimeType: item.mimeType,
    fileName: item.fileName,
    trimStartS: item.trimStartSeconds,
    trimEndS: item.trimEndSeconds,
    rotationDeg: item.rotationDegrees,
    durationS: item.durationSeconds,
    authorizationHeader: auth,
  );
}

Future<Map<String, dynamic>> _uploadSingleMediaItem({
  required ApiClient api,
  required CapturedPhoto item,
  required String auth,
}) async {
  final descriptor = _buildMediaDescriptor(item);
  if (auth.isEmpty) return _withInlineBase64Fallback(descriptor, item);
  try {
    final resp = await _uploadViaBestEndpoint(api: api, item: item, auth: auth);
    final url = (resp['url'] as String?)?.trim();
    if (url == null || url.isEmpty) return _withInlineBase64Fallback(descriptor, item);
    return {
      ...descriptor,
      'url': url,
      if (resp['mime_type'] is String) 'mime_type': resp['mime_type'],
      if (resp['size_bytes'] is num) 'size_bytes': resp['size_bytes'],
      if (resp['duration_s'] is num) 'duration_s': resp['duration_s'],
    };
  } on ApiHttpException catch (err) {
    recordHandledError('MediaUpload', err);
    if (err.statusCode >= 400 && err.statusCode < 500) rethrow;
    return _withInlineBase64Fallback(descriptor, item);
  } on Exception catch (err) {
    recordHandledError('MediaUpload', err);
    return _withInlineBase64Fallback(descriptor, item);
  }
}

/// Uploads up to 5 photos/videos within the 10 MB cumulative incident budget via raw or Base64 upload endpoints.
Future<List<Map<String, dynamic>>> uploadIncidentMediaItems({
  required ApiClient api,
  required List<CapturedPhoto> items,
  String? authorizationHeader,
}) async {
  if (items.isEmpty) return const [];
  if (items.length > kMaxIncidentMediaFiles) {
    throw StateError('Maksimal $kMaxIncidentMediaFiles file media per event.');
  }
  final totalBytes = items.fold<int>(0, (sum, item) => sum + item.sizeBytes);
  if (totalBytes > kMaxIncidentMediaTotalBytes) {
    throw StateError('Total ukuran media (${(totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB) melebihi batas 10 MB.');
  }
  final auth = authorizationHeader?.trim() ?? '';
  final out = <Map<String, dynamic>>[];
  for (final item in items) {
    out.add(await _uploadSingleMediaItem(api: api, item: item, auth: auth));
  }
  return out;
}
