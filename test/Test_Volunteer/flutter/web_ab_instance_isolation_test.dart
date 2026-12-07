import 'package:commencys/services/app_config.dart';
import 'package:commencys/services/auth/session_storage_adapter.dart';
import 'package:commencys/services/config/app_config_store.dart';
import 'package:commencys/services/config/web_instance_scope.dart';
import 'package:commencys/services/location/device_identity_helper.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemConfigStorage implements AppConfigStorage {
  String? saved;
  @override
  Future<void> deleteBaseUrl() async => saved = null;
  @override
  Future<String?> readBaseUrl() async => saved;
  @override
  Future<void> writeBaseUrl(String value) async => saved = value;
}

class _SpySecureStorage extends FlutterSecureStorage {
  final Map<String, String> values = <String, String>{};
  _SpySecureStorage();
  @override
  Future<String?> read({required String key, AppleOptions? iOptions, AndroidOptions? aOptions, LinuxOptions? lOptions, WebOptions? webOptions, AppleOptions? mOptions, WindowsOptions? wOptions}) async => values[key];
  @override
  Future<void> write({required String key, required String? value, AppleOptions? iOptions, AndroidOptions? aOptions, LinuxOptions? lOptions, WebOptions? webOptions, AppleOptions? mOptions, WindowsOptions? wOptions}) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
  @override
  Future<void> delete({required String key, AppleOptions? iOptions, AndroidOptions? aOptions, LinuxOptions? lOptions, WebOptions? webOptions, AppleOptions? mOptions, WindowsOptions? wOptions}) async => values.remove(key);
}

void main() {
  test('WebInstanceScope isolates session, device, widget, and api keys per instance query tag', () async {
    final uriA = Uri.parse('http://127.0.0.1:8080/?instance=user_a&api=http://127.0.0.1:8000/');
    final uriB = Uri.parse('http://127.0.0.1:8082/?instance=user_b&api=http://127.0.0.1:8001/');

    expect(resolveWebInstanceTag(uri: uriA), 'user_a');
    expect(resolveWebInstanceTag(uri: uriB), 'user_b');
    expect(resolveWebInstanceTag(uri: Uri.parse('http://127.0.0.1:8080/?instance=bad/../tag')), '');
    expect(scopedStorageKey('commencys.auth.session.v1', uri: uriA), 'commencys.auth.session.v1.user_a');
    expect(scopedStorageKey('commencys.auth.session.v1', uri: uriB), 'commencys.auth.session.v1.user_b');

    final spy = _SpySecureStorage();
    final storeA = SessionStorageAdapter(storage: spy, webUriOverride: uriA);
    final storeB = SessionStorageAdapter(storage: spy, webUriOverride: uriB);
    await storeA.writeRaw('token-user-a');
    await storeB.writeRaw('token-user-b');
    expect(await storeA.readRaw(), 'token-user-a');
    expect(await storeB.readRaw(), 'token-user-b');
    await storeA.deleteRaw();
    expect(await storeA.readRaw(), isNull);
    expect(await storeB.readRaw(), 'token-user-b');

    DeviceIdentityHelper.resetForTest();
    final devA = DeviceIdentityHelper.currentSync(uri: uriA);
    DeviceIdentityHelper.resetForTest();
    final devB = DeviceIdentityHelper.currentSync(uri: uriB);
    expect(devA.deviceId, contains('_user_a_'));
    expect(devB.deviceId, contains('_user_b_'));
    expect(DeviceIdentityHelper.effectiveStorageKey(uri: uriA), isNot(DeviceIdentityHelper.effectiveStorageKey(uri: uriB)));

    AppConfig.configureStorage(_MemConfigStorage());
    await AppConfig.loadSavedBaseUrl(webUriOverride: uriA);
    expect(AppConfig.baseUrl, 'http://127.0.0.1:8000');
    await AppConfig.resetBaseUrl();
    expect(resolveWebLoopbackApiDefault(uri: Uri.parse('http://localhost:8080/sos')), 'http://127.0.0.1:8000');
    expect(resolveWebLoopbackApiDefault(uri: Uri.parse('http://127.0.0.1:8080/map')), 'http://127.0.0.1:8000');
    expect(resolveWebLoopbackApiDefault(uri: Uri.parse('https://commensys.my.id/')), isNull);
  });
}
