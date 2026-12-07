import 'package:commencys/app_shell.dart';
import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/map_screen.dart';
import 'package:commencys/screens/settings/settings_location_card.dart';
import 'package:commencys/screens/settings_screen.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/widgets/map/osm_map.dart';
import 'package:commencys/widgets/sos/home/inform_event/inform_event_buffer_dialog.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

class FakeLocationService extends LocationService {
  LocationPermission permission = LocationPermission.denied;
  bool enabled = true;
  LocationAccess access = LocationAccess.denied;
  Position? position;
  int ensureCalls = 0;
  int appSettingsCalls = 0;
  int locationSettingsCalls = 0;

  @override
  Future<LocationPermission> permissionStatus() async => permission;

  @override
  Future<bool> serviceEnabled() async => enabled;

  @override
  Future<LocationAccess> ensurePermission() async {
    ensureCalls++;
    return access;
  }

  @override
  Future<Position> currentPosition() async {
    if (position == null) throw Exception('No position');
    return position!;
  }

  @override
  Future<bool> openAppSettings() async {
    appSettingsCalls++;
    return true;
  }

  @override
  Future<bool> openLocationSettings() async {
    locationSettingsCalls++;
    return true;
  }
}

void main() {
  test(
    'checkAccess distinguishes denial, permanent denial, and disabled service',
    () async {
      final location = FakeLocationService();
      expect(await location.checkAccess(), LocationAccess.denied);
      location.permission = LocationPermission.deniedForever;
      expect(await location.checkAccess(), LocationAccess.deniedForever);
      location.permission = LocationPermission.whileInUse;
      location.enabled = false;
      expect(await location.checkAccess(), LocationAccess.serviceDisabled);
      location.enabled = true;
      expect(await location.checkAccess(), LocationAccess.ready);
    },
  );

  testWidgets(
    'map checks permission at startup but requests only after a tap',
    (tester) async {
      final location = FakeLocationService();
      await tester.pumpWidget(MaterialApp(home: MapScreen(location: location)));
      await tester.pump();
      expect(find.text('Aktifkan izin lokasi'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Aktifkan izin lokasi')).dy, lessThan(220));
      expect(location.ensureCalls, 0);

      location.access = LocationAccess.deniedForever;
      await tester.tap(find.text('Aktifkan lokasi'));
      await tester.pump();
      expect(location.ensureCalls, 1);
      expect(find.text('Buka Settings aplikasi'), findsOneWidget);
      await tester.tap(find.text('Buka Settings aplikasi'));
      expect(location.appSettingsCalls, 1);
    },
  );

  testWidgets('map shows tile failure even when GPS also fails', (
    tester,
  ) async {
    final location = FakeLocationService()
      ..permission = LocationPermission.whileInUse;
    await tester.pumpWidget(MaterialApp(home: MapScreen(location: location)));
    await tester.pump();
    tester.widget<OsmMap>(find.byType(OsmMap)).onTileError();
    await tester.pump();
    expect(
      find.text('Posisi perangkat tidak tersedia. Coba lagi.'),
      findsOneWidget,
    );
    expect(
      find.text('Sebagian peta gagal dimuat. Periksa koneksi internet.'),
      findsOneWidget,
    );
  });

  testWidgets('manual pin works without location permission or GPS accuracy', (
    tester,
  ) async {
    final location = FakeLocationService();
    final api = ApiClient(
      baseUrl: 'http://commencys.test',
      client: MockClient((req) async {
        final body = req.body.isEmpty ? <String, dynamic>{} : jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'id': 'inc-pin-1', ...body}), 201);
      }),
    );
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    final liveLoc = LiveLocationController(
      locationService: location,
      api: api,
      authSession: auth,
      enablePositionStream: false,
    );
    Incident? submitted;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: FilledButton(
              onPressed: () async {
                submitted = await openInformEventBufferDialog(ctx, api: api, authSession: auth, liveLocation: liveLoc);
              },
              child: const Text('Buka Form Pin'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Buka Form Pin'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('inform_cat_Fasilitas')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('inform_loc_manual_btn')));
    await tester.pumpAndSettle();
    expect(location.ensureCalls, 0);

    final cancelFinder = find.byKey(const Key('location_picker_cancel_btn'));
    expect(cancelFinder, findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    final sheetMaterial = tester.widget<Material>(
      find.ancestor(of: find.text('Pilih pin lokasi kejadian'), matching: find.byType(Material)).first,
    );
    expect(sheetMaterial.color, Colors.white);
    expect(sheetMaterial.elevation, 0);
    expect((sheetMaterial.shape as RoundedRectangleBorder).side, BorderSide.none);
    expect(tester.widget<Text>(find.text('Pilih pin lokasi kejadian')).style?.color, Colors.black);
    expect(tester.widget<Text>(find.text('Cancel')).style?.color, Colors.black);
    expect(
      tester.widget<Text>(find.byKey(const Key('location_picker_resolved_label'))).style?.color,
      Colors.black,
    );
    expect(
      tester.getCenter(cancelFinder).dx,
      greaterThan(tester.getCenter(find.text('Pilih pin lokasi kejadian')).dx),
    );

    final nextBtnFinder = find.byKey(const Key('location_picker_continue_btn'));
    expect(find.text('Lanjut'), findsOneWidget);
    expect(find.text('Gunakan pin ini'), findsNothing);
    expect(tester.widget<FilledButton>(nextBtnFinder).onPressed, isNull);
    await tester.tap(nextBtnFinder);
    await tester.pump();
    expect(nextBtnFinder, findsOneWidget);

    await tester.tap(cancelFinder);
    await tester.pumpAndSettle();
    expect(nextBtnFinder, findsNothing);

    await tester.tap(find.byKey(const Key('inform_loc_manual_btn')));
    await tester.pumpAndSettle();
    tester.widget<OsmMap>(find.byType(OsmMap)).onTap!(
      const LatLng(-6.36, 106.83),
    );
    await tester.pump();
    expect(find.textContaining('Pin manual:'), findsNothing);
    expect(find.textContaining('-6.36'), findsNothing);
    expect(
      find.text('Jl. Prof. Dr. R. Slamet Iman Santoso, Kel. Pondok Cina, Kec. Beji, Kota Depok, Jawa Barat'),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(nextBtnFinder).onPressed, isNotNull);
    await tester.tap(nextBtnFinder);
    await tester.pumpAndSettle();
    final locInput = tester.widget<TextField>(find.byKey(const Key('inform_location_input')));
    expect(
      locInput.controller?.text,
      'Jl. Prof. Dr. R. Slamet Iman Santoso, Kel. Pondok Cina, Kec. Beji, Kota Depok, Jawa Barat',
    );
    await tester.enterText(find.byKey(const Key('inform_location_input')), 'Swadarma');
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('inform_location_dropdown')), findsOneWidget);
    await tester.tap(find.byKey(const Key('inform_location_option_0')));
    await tester.pumpAndSettle();
    expect(locInput.controller?.text, contains('Jl. Swadarma Raya'));
    expect(find.byKey(const Key('inform_location_verified_icon')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('inform_event_title_input')), 'Jalan Rusak');
    await tester.enterText(find.byKey(const Key('inform_event_desc_input')), 'Berlubang dekat pos');
    await tester.tap(find.byKey(const Key('inform_event_primary_btn')));
    await tester.pumpAndSettle();
    expect(submitted?.id, 'inc-pin-1');
    expect(submitted?.locationName, contains('Jl. Swadarma Raya'));
    liveLoc.dispose();
    auth.dispose();
    api.dispose();
  });

  testWidgets('Settings excludes removed cards & SettingsLocationCard surfaces permission status', (tester) async {
    final location = FakeLocationService();
    final api = ApiClient();
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = AuthSession.fromApiPayload({
        'access_token': 'tok-loc',
        'user': {
          'id': 'u_loc',
          'username': 'warga_loc',
          'display_name': 'Warga Lokasi',
          'role': 'reporter',
          'verified': true,
        },
        'survey': {'profession': 'Relawan Umum', 'interest_text': 'Evakuasi', 'survey_completed': true},
      });
    addTearDown(() {
      auth.dispose();
      api.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(home: SettingsScreen(location: location, authSession: auth, api: api)),
    );
    await tester.pump();
    expect(find.text('Izin Lokasi'), findsNothing);
    expect(find.text('Bahasa Indonesia aktif. Bahasa lain belum tersedia.'), findsNothing);
    expect(find.byKey(const Key('settings_widget_switch')), findsNothing);
    expect(find.byKey(const Key('settings_sign_out_btn')), findsOneWidget);
    expect(location.ensureCalls, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(location.ensureCalls, 0);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsLocationCard(
            permission: LocationPermission.denied,
            serviceEnabled: true,
            loading: false,
            message: null,
            onActivate: () {},
            onOpenSettings: () {},
          ),
        ),
      ),
    );
    expect(find.textContaining('Belum diizinkan / ditolak'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsLocationCard(
            permission: LocationPermission.deniedForever,
            serviceEnabled: true,
            loading: false,
            message: null,
            onActivate: () {},
            onOpenSettings: () {},
          ),
        ),
      ),
    );
    expect(find.textContaining('Ditolak permanen'), findsOneWidget);
  });

  testWidgets('fifth navigation destination is Settings', (tester) async {
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        if (req.url.path.contains('/calendar') || req.url.path.contains('/stats')) {
          return http.Response('{}', 200);
        }
        return http.Response('[]', 200);
      }),
    );
    final auth = AuthSessionService(api: api, inMemoryOnly: true)
      ..sessionNotifier.value = AuthSession.fromApiPayload({
        'access_token': 'tok-tab4',
        'user': {
          'id': 'u_tab4',
          'username': 'warga_tab4',
          'display_name': 'Warga Tab4',
          'role': 'reporter',
          'verified': true,
        },
        'survey': {'profession': 'Relawan Umum', 'interest_text': 'Evakuasi', 'survey_completed': true},
      });
    addTearDown(() {
      auth.dispose();
      api.dispose();
    });

    await tester.pumpWidget(MaterialApp(home: AppShell(initialTab: 4, api: api, authSession: auth)));
    await tester.pumpAndSettle();
    expect(find.text('Buat'), findsNothing);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      4,
    );
    expect(find.text('Personal Info'), findsOneWidget);
    expect(find.byKey(const Key('settings_widget_switch')), findsNothing);
    expect(
      find.text('Bahasa Indonesia aktif. Bahasa lain belum tersedia.'),
      findsNothing,
    );
  });
}
