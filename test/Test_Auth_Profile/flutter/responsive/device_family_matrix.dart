import 'dart:convert';

import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/location_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class DeviceFamilyProfile {
  final String name;
  final Size logicalSize;
  final double dpr;
  final FakeViewPadding viewPadding;
  final FakeViewPadding viewInsets;
  final double textScale;

  const DeviceFamilyProfile({
    required this.name,
    required this.logicalSize,
    required this.dpr,
    this.viewPadding = FakeViewPadding.zero,
    this.viewInsets = FakeViewPadding.zero,
    this.textScale = 1.0,
  });
}

const List<DeviceFamilyProfile> kFourPlusDeviceFamilies = [
  DeviceFamilyProfile(
    name: 'compact_small_phone_320x568',
    logicalSize: Size(320, 568),
    dpr: 2.0,
    viewPadding: FakeViewPadding(top: 24),
  ),
  DeviceFamilyProfile(
    name: 'flagship_notch_phone_390x844',
    logicalSize: Size(390, 844),
    dpr: 3.0,
    viewPadding: FakeViewPadding(top: 47, bottom: 34),
  ),
  DeviceFamilyProfile(
    name: 'foldable_tablet_portrait_768x1024',
    logicalSize: Size(768, 1024),
    dpr: 2.0,
    viewPadding: FakeViewPadding(top: 24, bottom: 20),
  ),
  DeviceFamilyProfile(
    name: 'mobile_landscape_844x390',
    logicalSize: Size(844, 390),
    dpr: 3.0,
    viewPadding: FakeViewPadding(left: 47, right: 47, bottom: 21),
  ),
  DeviceFamilyProfile(
    name: 'desktop_macos_1440x900',
    logicalSize: Size(1440, 900),
    dpr: 1.0,
  ),
];

const DeviceFamilyProfile kZoomedCompactPhone = DeviceFamilyProfile(
  name: 'zoomed_compact_phone_360x640_140pct',
  logicalSize: Size(360, 640),
  dpr: 2.0,
  viewPadding: FakeViewPadding(top: 24),
  textScale: 1.4,
);

const DeviceFamilyProfile kKeyboardOpenPhone = DeviceFamilyProfile(
  name: 'flagship_phone_keyboard_open',
  logicalSize: Size(390, 844),
  dpr: 3.0,
  viewPadding: FakeViewPadding(top: 47, bottom: 34),
  viewInsets: FakeViewPadding(bottom: 300),
);

Future<void> configureDeviceProfile(WidgetTester tester, DeviceFamilyProfile profile) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = profile.logicalSize;
  tester.view.viewPadding = profile.viewPadding;
  tester.view.padding = profile.viewPadding;
  tester.view.viewInsets = profile.viewInsets;
}

void resetDeviceProfile(WidgetTester tester) {
  tester.view.resetPhysicalSize();
  tester.view.resetDevicePixelRatio();
  tester.view.resetViewPadding();
  tester.view.resetPadding();
  tester.view.resetViewInsets();
}

Widget wrapWithProfile(DeviceFamilyProfile profile, Widget child) {
  return MediaQuery(
    data: MediaQueryData(
      size: profile.logicalSize,
      devicePixelRatio: profile.dpr,
      padding: EdgeInsets.fromLTRB(
        profile.viewPadding.left,
        profile.viewPadding.top,
        profile.viewPadding.right,
        profile.viewPadding.bottom,
      ),
      viewPadding: EdgeInsets.fromLTRB(
        profile.viewPadding.left,
        profile.viewPadding.top,
        profile.viewPadding.right,
        profile.viewPadding.bottom,
      ),
      viewInsets: EdgeInsets.fromLTRB(
        profile.viewInsets.left,
        profile.viewInsets.top,
        profile.viewInsets.right,
        profile.viewInsets.bottom,
      ),
      textScaler: TextScaler.linear(profile.textScale),
      disableAnimations: true,
    ),
    child: MaterialApp(home: child),
  );
}

class ResponsiveAuditCollector {
  final List<String> failures = [];

  void recordFlutterErrors(WidgetTester tester, String contextLabel) {
    Object? ex = tester.takeException();
    while (ex != null) {
      final raw = ex.toString();
      final lines = raw.split('\n');
      final firstLine = lines.first.trim();
      var loc = lines.firstWhere((l) => l.contains('file:///') || l.contains('lib/'), orElse: () => '').trim();
      if (loc.isEmpty && ex is FlutterError) {
        for (final node in ex.diagnostics) {
          final txt = node.toString();
          if (txt.contains('file:///') || txt.contains('lib/')) {
            loc = txt.replaceAll('\n', ' ').trim();
            break;
          }
        }
      }
      failures.add(loc.isEmpty ? '[$contextLabel] $firstLine' : '[$contextLabel] $firstLine @ $loc');
      ex = tester.takeException();
    }
  }

  void checkInsideViewportWidth(WidgetTester tester, Finder finder, DeviceFamilyProfile profile, String contextLabel, {String? label}) {
    if (finder.evaluate().isEmpty) {
      failures.add('[$contextLabel] missing finder ${label ?? finder}');
      return;
    }
    final rect = tester.getRect(finder);
    if (rect.left < -0.5) failures.add('[$contextLabel] ${label ?? finder} spilled left (${rect.left})');
    if (rect.right > profile.logicalSize.width + 0.5) {
      failures.add('[$contextLabel] ${label ?? finder} spilled right (${rect.right} > ${profile.logicalSize.width})');
    }
  }

  void checkTapTargetAtLeast44(WidgetTester tester, Finder finder, String contextLabel, {String? label}) {
    if (finder.evaluate().isEmpty) {
      failures.add('[$contextLabel] missing finder ${label ?? finder}');
      return;
    }
    final size = tester.getSize(finder);
    if (size.width < 44.0 || size.height < 44.0) {
      failures.add('[$contextLabel] ${label ?? finder} tap size ${size.width}x${size.height} < 44x44');
    }
  }

  void checkCondition(bool ok, String message) {
    if (!ok) failures.add(message);
  }
}

class ResponsiveStubLocation extends LocationService {
  @override
  Future<LocationAccess> checkAccess() async => LocationAccess.ready;
  @override
  Future<LocationAccess> ensurePermission() async => LocationAccess.ready;
  @override
  Future<LocationPermission> permissionStatus() async => LocationPermission.whileInUse;
  @override
  Future<bool> serviceEnabled() async => true;
  @override
  Future<Position> currentPosition() async => Position(
    latitude: -6.364, longitude: 106.828, timestamp: DateTime(2026),
    accuracy: 8.0, altitude: 0, altitudeAccuracy: 0, heading: 0, headingAccuracy: 0, speed: 0, speedAccuracy: 0,
  );
}

Future<(ApiClient, AuthSessionService)> buildResponsiveAuthFixture({String role = 'volunteer'}) async {
  final api = ApiClient(
    baseUrl: 'http://127.0.0.1:8000',
    client: MockClient((req) async {
      if (req.url.path == '/api/auth/login') {
        return http.Response(jsonEncode({
          'access_token': 'tok-resp',
          'user': {
            'id': 'usr_resp_1', 'username': 'nadia_md_longname', 'display_name': 'dr. Nadia Kusuma',
            'role': role, 'verified': true, 'phone': '+628117998790', 'email': 'nadia.kusuma@commensys.my.id',
            'created_at': '2026-05-01T08:00:00Z', 'avatar_color': '#1D4ED8',
          },
          'survey': {
            'profession': 'Dokter Spesialis Ortopedi',
            'interest_text': 'Membantu cedera kaki, evakuasi cepat, dan triase medis darurat lapangan',
            'survey_completed': true,
          },
        }), 200);
      }
      if (req.url.path == '/api/incidents') {
        return http.Response(jsonEncode([
          {
            'id': 'inc-resp-1', 'title': 'Kecelakaan Sepeda Motor Dekat Gerbang Utama Kampus',
            'description': 'Korban mengalami cedera pergelangan kaki kanan dan butuh perban.',
            'category': 'medical', 'urgency': 'P2', 'status': 'offered',
            'offered_to': 'usr_resp_1', 'offered_to_list': ['usr_resp_1'],
            'latitude': -6.364, 'longitude': 106.828, 'location_name': 'Gerbang Utama',
            'location_source': 'gps', 'created_at': '2026-11-18T03:00:00Z',
            'survey_match': {'score': 0.88, 'band': 'strong', 'matched_profession': 'Dokter'},
          },
        ]), 200);
      }
      if (req.url.path == '/api/volunteer/tasks') {
        return http.Response(jsonEncode([
          {
            'offer_id': 'off-resp-1', 'id': 'inc-resp-1', 'title': 'Cedera Kaki Darurat Lapangan',
            'description': 'Butuh pertolongan pertama segera pada sisi timur lapangan.',
            'category': 'medical', 'urgency': 'P1', 'status': 'offered', 'offer_status': 'offered',
            'latitude': -6.364, 'longitude': 106.828, 'distance_m': 420, 'location_source': 'gps',
            'created_at': '2026-11-18T03:00:00Z', 'triage_status': 'completed',
          },
        ]), 200);
      }
      if (req.url.path == '/api/auth/password/recommend') {
        return http.Response(jsonEncode({'password': 'WargaSiaga#902'}), 200);
      }
      if (req.url.path == '/api/auth/me/calendar') {
        return http.Response(jsonEncode({
          'max_days': 366, 'total_requests': 1, 'total_volunteers': 0,
          'dates': {
            '2026-11-15': {
              'has_request': true, 'has_volunteer': false,
              'items': [{
                'id': 'inc-resp-1', 'activity_type': 'request_ticket', 'activity_label': 'Request Ticket',
                'title': 'Cedera Gerbang Kampus', 'brief_explanation': 'Korban butuh perban di dekat pos.',
                'date_key': '2026-11-15', 'time_local': '10:00', 'time_wib': '10:00',
              }],
            },
          },
        }), 200);
      }
      if (req.url.path == '/api/auth/me/stats') {
        return http.Response(jsonEncode({
          'user_summary': {'id': 'usr_resp_1', 'username': 'nadia_md_longname', 'display_name': 'dr. Nadia Kusuma', 'role': role, 'verified': true, 'profession': 'Dokter Spesialis Ortopedi', 'phone': '+628117998790'},
          'total_activities': 2, 'overall_completion_pct': 50,
          'total_requests': 1, 'resolved_requests': 0, 'request_delta_month': 1, 'request_completion_pct': 0,
          'total_volunteers': 1, 'resolved_volunteers': 1, 'volunteer_delta_month': 1, 'volunteer_completion_pct': 100,
          'peak_month_total': 2,
          'months': [
            {'month_key': '2025-12', 'label': 'Des', 'full_label': 'Des 2025', 'requests': 0, 'volunteers': 0, 'resolved': 0, 'total': 0},
            {'month_key': '2026-01', 'label': 'Jan', 'full_label': 'Jan 2026', 'requests': 0, 'volunteers': 0, 'resolved': 0, 'total': 0},
            {'month_key': '2026-02', 'label': 'Feb', 'full_label': 'Feb 2026', 'requests': 0, 'volunteers': 0, 'resolved': 0, 'total': 0},
            {'month_key': '2026-03', 'label': 'Mar', 'full_label': 'Mar 2026', 'requests': 0, 'volunteers': 0, 'resolved': 0, 'total': 0},
            {'month_key': '2026-04', 'label': 'Apr', 'full_label': 'Apr 2026', 'requests': 0, 'volunteers': 0, 'resolved': 0, 'total': 0},
            {'month_key': '2026-05', 'label': 'Mei', 'full_label': 'Mei 2026', 'requests': 0, 'volunteers': 0, 'resolved': 0, 'total': 0},
            {'month_key': '2026-06', 'label': 'Jun', 'full_label': 'Jun 2026', 'requests': 0, 'volunteers': 0, 'resolved': 0, 'total': 0},
            {'month_key': '2026-07', 'label': 'Jul', 'full_label': 'Jul 2026', 'requests': 0, 'volunteers': 0, 'resolved': 0, 'total': 0},
            {'month_key': '2026-08', 'label': 'Agu', 'full_label': 'Agu 2026', 'requests': 0, 'volunteers': 0, 'resolved': 0, 'total': 0},
            {'month_key': '2026-09', 'label': 'Sep', 'full_label': 'Sep 2026', 'requests': 0, 'volunteers': 0, 'resolved': 0, 'total': 0},
            {'month_key': '2026-10', 'label': 'Okt', 'full_label': 'Okt 2026', 'requests': 0, 'volunteers': 0, 'resolved': 0, 'total': 0},
            {'month_key': '2026-11', 'label': 'Nov', 'full_label': 'Nov 2026', 'requests': 1, 'volunteers': 1, 'resolved': 1, 'total': 2},
          ],
        }), 200);
      }
      if (req.url.path.contains('presence')) {
        return http.Response(req.url.path.endsWith('/users') ? '[]' : jsonEncode({'ok': true}), 200);
      }
      return http.Response('[]', 200);
    }),
  );
  final auth = AuthSessionService(api: api, inMemoryOnly: true);
  await auth.signIn(username: 'nadia_md_longname', password: 'pw');
  return (api, auth);
}
