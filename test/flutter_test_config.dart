import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';

/// Konfigurasi global `flutter test` untuk mencegah stall atau flood HTTP saat
/// widget `OsmMap` (`flutter_map`) memuat tile peta eksternal di test runner.
/// Request loopback/lokal (`127.0.0.1` / `localhost`) tetap diteruskan normal.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = _FastOfflineTileHttpOverrides();
  await testMain();
}

final Uint8List _kTransparentTilePng = Uint8List.fromList(const <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

class _FastOfflineTileHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final inner = super.createHttpClient(context);
    return _TileShortCircuitHttpClient(inner);
  }
}

class _TileShortCircuitHttpClient implements HttpClient {
  final HttpClient _inner;
  _TileShortCircuitHttpClient(this._inner);

  bool _isExternalTileHost(Uri url) =>
      url.host.endsWith('tile.openstreetmap.org') ||
      url.host.endsWith('openstreetmap.org');

  Uri _hostUri(String host, int port, String path) => Uri(
        scheme: port == 443 ? 'https' : 'http',
        host: host,
        port: port,
        path: path,
      );

  @override
  bool get autoUncompress => _inner.autoUncompress;
  @override
  set autoUncompress(bool value) => _inner.autoUncompress = value;

  @override
  Duration? get connectionTimeout => _inner.connectionTimeout;
  @override
  set connectionTimeout(Duration? value) => _inner.connectionTimeout = value;

  @override
  Duration get idleTimeout => _inner.idleTimeout;
  @override
  set idleTimeout(Duration value) => _inner.idleTimeout = value;

  @override
  int? get maxConnectionsPerHost => _inner.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? value) =>
      _inner.maxConnectionsPerHost = value;

  @override
  String? get userAgent => _inner.userAgent;
  @override
  set userAgent(String? value) => _inner.userAgent = value;

  @override
  set authenticate(
          Future<bool> Function(Uri url, String scheme, String? realm)? f) =>
      _inner.authenticate = f;

  @override
  set authenticateProxy(
          Future<bool> Function(
                  String host, int port, String scheme, String? realm)?
              f) =>
      _inner.authenticateProxy = f;

  @override
  set badCertificateCallback(
          bool Function(X509Certificate cert, String host, int port)?
              callback) =>
      _inner.badCertificateCallback = callback;

  @override
  set connectionFactory(
          Future<ConnectionTask<Socket>> Function(
                  Uri url, String? proxyHost, int? proxyPort)?
              f) =>
      _inner.connectionFactory = f;

  @override
  set findProxy(String Function(Uri url)? f) => _inner.findProxy = f;

  @override
  set keyLog(Function(String line)? callback) => _inner.keyLog = callback;

  @override
  void addCredentials(
          Uri url, String realm, HttpClientCredentials credentials) =>
      _inner.addCredentials(url, realm, credentials);

  @override
  void addProxyCredentials(String host, int port, String realm,
          HttpClientCredentials credentials) =>
      _inner.addProxyCredentials(host, port, realm, credentials);

  @override
  void close({bool force = false}) => _inner.close(force: force);

  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      _isExternalTileHost(url) ? _StubTileHttpRequest(url) : _inner.getUrl(url);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _isExternalTileHost(url)
          ? _StubTileHttpRequest(url)
          : _inner.openUrl(method, url);

  @override
  Future<HttpClientRequest> get(String host, int port, String path) async {
    final uri = _hostUri(host, port, path);
    return _isExternalTileHost(uri)
        ? _StubTileHttpRequest(uri)
        : _inner.get(host, port, path);
  }

  @override
  Future<HttpClientRequest> head(String host, int port, String path) async {
    final uri = _hostUri(host, port, path);
    return _isExternalTileHost(uri)
        ? _StubTileHttpRequest(uri)
        : _inner.head(host, port, path);
  }

  @override
  Future<HttpClientRequest> headUrl(Uri url) async =>
      _isExternalTileHost(url)
          ? _StubTileHttpRequest(url)
          : _inner.headUrl(url);

  @override
  Future<HttpClientRequest> open(
          String method, String host, int port, String path) async {
    final uri = _hostUri(host, port, path);
    return _isExternalTileHost(uri)
        ? _StubTileHttpRequest(uri)
        : _inner.open(method, host, port, path);
  }

  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      _inner.patch(host, port, path);

  @override
  Future<HttpClientRequest> patchUrl(Uri url) => _inner.patchUrl(url);

  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      _inner.post(host, port, path);

  @override
  Future<HttpClientRequest> postUrl(Uri url) async =>
      _isExternalTileHost(url)
          ? _StubTileHttpRequest(url)
          : _inner.postUrl(url);

  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      _inner.put(host, port, path);

  @override
  Future<HttpClientRequest> putUrl(Uri url) => _inner.putUrl(url);

  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      _inner.delete(host, port, path);

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => _inner.deleteUrl(url);
}

class _StubTileHttpRequest implements HttpClientRequest {
  @override
  final Uri uri;
  final HttpHeaders _headers = _StubHttpHeaders();
  final Completer<HttpClientResponse> _doneCompleter =
      Completer<HttpClientResponse>();

  _StubTileHttpRequest(this.uri);

  @override
  HttpHeaders get headers => _headers;

  @override
  void add(List<int> data) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  Future<void> flush() async {}

  @override
  Future<HttpClientResponse> get done => _doneCompleter.future;

  @override
  void abort([Object? exception, StackTrace? stackTrace]) {}

  @override
  Future<HttpClientResponse> close() async {
    final resp = _StubTileHttpResponse();
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete(resp);
    }
    return resp;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _StubTileHttpResponse extends Stream<List<int>>
    implements HttpClientResponse {
  final HttpHeaders _headers = _StubHttpHeaders();

  @override
  int get statusCode => HttpStatus.ok;

  @override
  String get reasonPhrase => 'OK';

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  List<RedirectInfo> get redirects => const <RedirectInfo>[];

  @override
  int get contentLength => _kTransparentTilePng.length;

  @override
  HttpHeaders get headers => _headers;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable([_kTransparentTilePng]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _StubHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _map = <String, List<String>>{
    'content-type': <String>['image/png'],
  };

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    final k = name.toLowerCase();
    _map.putIfAbsent(k, () => <String>[]).add(value.toString());
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _map[name.toLowerCase()] = <String>[value.toString()];
  }

  @override
  String? value(String name) => _map[name.toLowerCase()]?.firstOrNull;

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _map.forEach(action);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
