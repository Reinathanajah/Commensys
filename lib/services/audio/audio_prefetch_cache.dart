import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../app_error_logger.dart';

typedef AudioBlobFetcher = Future<({Uint8List bytes, String mimeType})?> Function(
  Uri uri,
  Map<String, String>? headers,
);

/// Bounded LRU audio prefetch cache that turns `/api/media/*` voice notes into
/// instant zero-network `data:` URIs across Event Detail, Homepage, Alerts, and Map.
class AudioPrefetchCache {
  static const int maxEntries = 12;
  static const int maxEntryBytes = 2 * 1024 * 1024;

  final AudioBlobFetcher _fetcher;
  final LinkedHashMap<String, String> _cachedDataUris = LinkedHashMap<String, String>();
  final Map<String, Future<String?>> _inFlight = <String, Future<String?>>{};

  AudioPrefetchCache({AudioBlobFetcher? fetcher}) : _fetcher = fetcher ?? _defaultHttpFetch;

  int get cachedCount => _cachedDataUris.length;

  static String _inferMime(Uri uri, String? contentType) {
    final headerMime = (contentType ?? '').split(';').first.trim().toLowerCase();
    if (headerMime.startsWith('audio/')) return headerMime;
    final path = uri.path.toLowerCase();
    if (path.endsWith('.wav')) return 'audio/wav';
    if (path.endsWith('.m4a') || path.endsWith('.mp4')) return 'audio/mp4';
    if (path.endsWith('.ogg')) return 'audio/ogg';
    return 'audio/webm';
  }

  static Future<({Uint8List bytes, String mimeType})?> _defaultHttpFetch(
    Uri uri,
    Map<String, String>? headers,
  ) async {
    final resp = await http.get(uri, headers: headers).timeout(const Duration(seconds: 6));
    if (resp.statusCode != 200 || resp.bodyBytes.isEmpty || resp.bodyBytes.length > maxEntryBytes) {
      return null;
    }
    return (bytes: resp.bodyBytes, mimeType: _inferMime(uri, resp.headers['content-type']));
  }

  String? lookupCachedDataUri(String url) {
    final existing = _cachedDataUris.remove(url);
    if (existing != null) _cachedDataUris[url] = existing;
    return existing;
  }

  Future<String?> prefetch(String url, {String? authorizationHeader}) {
    if (url.isEmpty || url.startsWith('data:')) return Future<String?>.value(null);
    final hit = lookupCachedDataUri(url);
    if (hit != null) return Future<String?>.value(hit);
    final pending = _inFlight[url];
    if (pending != null) return pending;

    final uri = Uri.tryParse(url);
    if (uri == null || (!uri.isScheme('http') && !uri.isScheme('https'))) {
      return Future<String?>.value(null);
    }
    final headers = (authorizationHeader != null && authorizationHeader.trim().isNotEmpty)
        ? <String, String>{'Authorization': authorizationHeader.trim()}
        : null;

    final task = _runFetch(url, uri, headers);
    _inFlight[url] = task;
    return task;
  }

  Future<String?> _runFetch(String url, Uri uri, Map<String, String>? headers) async {
    try {
      final fetched = await _fetcher(uri, headers);
      if (fetched == null || fetched.bytes.isEmpty || fetched.bytes.length > maxEntryBytes) {
        return null;
      }
      final encoded = 'data:${fetched.mimeType};base64,${base64Encode(fetched.bytes)}';
      _cachedDataUris.remove(url);
      while (_cachedDataUris.length >= maxEntries) {
        _cachedDataUris.remove(_cachedDataUris.keys.first);
      }
      _cachedDataUris[url] = encoded;
      return encoded;
    } on Exception catch (err, st) {
      recordHandledError('audio.prefetch_cache', err, st);
      return null;
    } finally {
      unawaited(_inFlight.remove(url));
    }
  }

  void clear() {
    _cachedDataUris.clear();
    _inFlight.clear();
  }
}
