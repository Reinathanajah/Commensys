import 'dart:async';

import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/widgets/map/osm_map.dart';
import 'package:commencys/widgets/sos/home/inform_event/inform_event_buffer_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../../../Test_Support/flutter/auth_report_fakes.dart';

const _auto = Key('inform_loc_gps_btn');
const _submit = Key('inform_event_primary_btn');
const _confirmPin = Key('location_picker_continue_btn');
const _description = Key('inform_event_desc_input');

class _Gps extends FakeLocationService {
  bool loseFix = false;

  @override
  Future<Position> currentPosition() async {
    if (loseFix) throw TimeoutException('Missing GPS fix');
    return super.currentPosition();
  }
}

Future<Map<String, dynamic>> _openForm(
  WidgetTester tester,
  FakeLocationService gps, {
  bool cachedFix = false,
  bool emergency = false,
}) async {
  final state = <String, dynamic>{};
  final api = buildStatefulFakeApi(state);
  final auth = AuthSessionService(api: api, inMemoryOnly: true);
  final location = LiveLocationController(
    locationService: gps,
    api: api,
    authSession: auth,
    enablePositionStream: false,
  );
  if (cachedFix) await location.acquireInitialPosition();
  addTearDown(() {
    location.dispose();
    auth.dispose();
    api.dispose();
  });
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => openInformEventBufferDialog(
              context,
              api: api,
              authSession: auth,
              liveLocation: location,
              initialCategory: 'Kebakaran',
              initialEmergencySos: emergency,
              initialStep: 1,
            ),
            child: const Text('Buka laporan'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Buka laporan'));
  await tester.pumpAndSettle();
  return state;
}

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

void main() {
  for (final access in [
    LocationAccess.denied,
    LocationAccess.deniedForever,
    LocationAccess.serviceDisabled,
  ]) {
    testWidgets('Auto opens the pin picker for ${access.name}', (tester) async {
      final state = await _openForm(tester, _Gps()..access = access);
      await _tap(tester, _auto);
      expect(find.byKey(_confirmPin), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(_confirmPin)).onPressed,
        isNull,
      );
      expect(state['lastPayload'], isNull);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byKey(_description), findsOneWidget);
    });
  }

  testWidgets('A lost GPS fix invalidates cached GPS for this report', (
    tester,
  ) async {
    final gps = _Gps();
    final state = await _openForm(
      tester,
      gps,
      cachedFix: true,
      emergency: true,
    );
    await tester.enterText(find.byKey(_description), 'Draf laporan lokasi');
    gps.loseFix = true;
    await _tap(tester, _auto);
    expect(find.byKey(_confirmPin), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Draf laporan lokasi'), findsOneWidget);
    await _tap(tester, _submit);
    expect(find.byKey(_confirmPin), findsOneWidget);
    expect(state['lastPayload'], isNull);
  });

  testWidgets('GPS above 50 m falls back to the confirmed manual coordinates', (
    tester,
  ) async {
    final gps = _Gps()..accuracyM = 70;
    final state = await _openForm(tester, gps, cachedFix: true);
    await tester.enterText(
      find.byKey(_description),
      'Pengujian akurasi lokasi',
    );
    await _tap(tester, _submit);
    expect(find.byKey(_confirmPin), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await _tap(tester, _auto);
    expect(find.byKey(_confirmPin), findsOneWidget);
    expect(state['lastPayload'], isNull);

    const picked = LatLng(-6.36, 106.83);
    tester.widget<OsmMap>(find.byType(OsmMap)).onTap!(picked);
    await tester.pumpAndSettle();
    await _tap(tester, _confirmPin);
    expect(find.byKey(_description), findsOneWidget);
    expect(state['lastPayload'], isNull);
    await _tap(tester, _submit);
    final payload = state['lastPayload'] as Map<String, dynamic>;
    expect(payload['location_source'], 'manual');
    expect(payload['latitude'], picked.latitude);
    expect(payload['longitude'], picked.longitude);
    expect(payload['accuracy_m'], isNull);
    expect(payload['description'], 'Pengujian akurasi lokasi');
  });

  testWidgets('Turning location off invalidates cached GPS on submit', (
    tester,
  ) async {
    final gps = _Gps();
    final state = await _openForm(
      tester,
      gps,
      cachedFix: true,
      emergency: true,
    );
    gps.access = LocationAccess.serviceDisabled;
    await _tap(tester, _submit);
    expect(find.byKey(_confirmPin), findsOneWidget);
    expect(state['lastPayload'], isNull);
  });

  testWidgets('A GPS fix at exactly 50 m remains usable', (tester) async {
    final state = await _openForm(
      tester,
      _Gps()..accuracyM = 50,
      emergency: true,
    );
    await _tap(tester, _auto);
    expect(find.byKey(_confirmPin), findsNothing);
    await _tap(tester, _submit);
    final payload = state['lastPayload'] as Map<String, dynamic>;
    expect(payload['location_source'], 'gps');
    expect(payload['accuracy_m'], 50);
    expect(payload['quick_sos'], isTrue);
  });
}
