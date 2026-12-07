import 'dart:async';
import 'dart:convert';

import 'package:commencys/models/incident.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/calls/call_models.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_dialog.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';
import 'package:commencys/widgets/sos/home/ticket_pile/ticket_profile_relation_toggles.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeSocket extends CoordinationSocket {
  final StreamController<Map<String, dynamic>> _ctrl = StreamController<Map<String, dynamic>>.broadcast();
  _FakeSocket() : super(url: 'ws://127.0.0.1:8000/ws/alerts');
  @override
  Stream<Map<String, dynamic>> get messages => _ctrl.stream;
  void emit(Map<String, dynamic> frame) => _ctrl.add(frame);
  @override
  Future<void> dispose() async => _ctrl.close();
}

void main() {
  test('formatVolunteerChipName converts ALL CAPS and caps display name at 12 chars', () {
    expect(formatVolunteerChipName('Reinathan Ezkhiel'), 'Reinathan...');
    expect(formatVolunteerChipName('REINATHAN EZKIEL'), 'Reinathan...');
    expect(formatVolunteerChipName('Hendra Wijaya'), 'Hendra Wi...');
    expect(formatVolunteerChipName('BUDI'), 'Budi');
    expect(formatVolunteerChipName('Ayu Lestari'), 'Ayu Lestari');
    expect('Reinathan...'.length, 12);
  });

  testWidgets('Volunteers grid fits 2 per row in invisible bounded grey-scroll box & opens full See Profile parity (Joined + Mute/Block + Call)', (tester) async {
    Future<void> verifyForWidth(double width) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() { tester.view.resetPhysicalSize(); tester.view.resetDevicePixelRatio(); });

      final startedCalls = <(CallMediaMode, String)>[];
      final volunteers = List<Map<String, dynamic>>.generate(12, (i) => {
        'user_id': 'vol_$i',
        'display_name': i == 0 ? 'REINATHAN EZKIEL' : 'Relawan Panjang $i',
        'role': 'volunteer',
        'joined_at': '2026-10-05T08:00:00Z',
        'bio': 'Relawan siap bantu warga sekitar.',
        'profession': 'Teknisi',
        'interest_text': 'Evakuasi dan logistik',
        'last_event': {'id': 'INC-LAST-1', 'title': 'Evakuasi Pohon Tumbang', 'completed_at': '2026-11-26T08:00:00Z'},
        'is_online': i.isEven,
        'request_ticket_count': i + 1,
        'volunteering_done_count': (i * 2) + 3,
      });

      final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: MockClient((req) async {
        if (req.url.path == '/api/incidents/INC-VOL-1/participants') {
          return http.Response(jsonEncode({
            'event_id': 'INC-VOL-1', 'status': 'accepted', 'active': true, 'reporter_id': 'usr_rep_1',
            'volunteers': volunteers, 'accepted_volunteer_ids': [for (var i = 0; i < 12; i++) 'vol_$i'],
          }), 200);
        }
        if (req.url.path == '/api/incidents/INC-VOL-1/reporter-profile') {
          return http.Response(jsonEncode({'user_id': 'usr_rep_1', 'display_name': 'Pelapor Utama', 'request_ticket_count': 2, 'volunteering_done_count': 1}), 200);
        }
        return http.Response('{}', 404);
      }));
      final sock = _FakeSocket();
      addTearDown(() { sock.dispose(); api.dispose(); });

      final inc = Incident.fromMap({
        'id': 'INC-VOL-1', 'title': 'Aksi Bersih Lingkungan', 'description': 'Butuh relawan lapangan',
        'category': 'facility', 'urgency': 'P2', 'status': 'accepted', 'reporter_ref': 'usr_rep_1',
        'reporter_name': 'Pelapor Utama', 'accepted_volunteer_ids': ['vol_0', 'vol_1'],
        'latitude': -6.22, 'longitude': 106.76, 'created_at': '2026-11-20T04:00:00Z',
      });

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pumpWidget(MaterialApp(
        key: ValueKey<String>('app_$width'),
        home: Scaffold(
          body: HomeTicketDetailDialog(
            key: ValueKey<String>('dialog_$width'),
            entry: HomeTicketEntry(incident: inc), userRole: 'reporter', currentUserId: 'usr_rep_1',
            authorizationHeader: 'Bearer tok_rep', api: api, socket: sock,
            onStartCall: (mode, targetId) async { startedCalls.add((mode, targetId)); return false; },
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // Subtitle "Volunteers" strictly below "AI Notes"
      expect(tester.getTopLeft(find.text('Volunteers')).dy, greaterThan(tester.getBottomLeft(find.text('AI Notes')).dy));

      // Scroll Event Detail body down onto the Volunteers box & keep Row 0 + Row 1 framed
      final chip0 = find.byKey(const Key('volunteer_chip_vol_0'));
      final chip1 = find.byKey(const Key('volunteer_chip_vol_1'));
      final chip2 = find.byKey(const Key('volunteer_chip_vol_2'));
      await tester.ensureVisible(find.byKey(const Key('ticket_volunteers_scroll_bounds')));
      await tester.pumpAndSettle();

      final boundsSize = tester.getSize(find.byKey(const Key('ticket_volunteers_scroll_bounds')));
      expect(boundsSize.height, lessThanOrEqualTo(132.5));

      // First two chips align side by side on the exact same row, Row 2 sits cleanly below
      expect((tester.getTopLeft(chip0).dy - tester.getTopLeft(chip1).dy).abs(), lessThan(1.0));
      expect(tester.getTopLeft(chip1).dx, greaterThan(tester.getTopRight(chip0).dx));
      expect(tester.getTopLeft(chip2).dy, greaterThan(tester.getBottomLeft(chip0).dy));

      // Verify invisible bounded inner list can scroll to reveal 12th participant without elongating box
      await tester.drag(find.byKey(const Key('ticket_volunteers_scroll_view')), const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('volunteer_chip_vol_11')), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('ticket_volunteers_scroll_bounds'))).height, lessThanOrEqualTo(132.5));

      // Scroll back to top of inner list before inspecting/tapping chip0
      await tester.drag(find.byKey(const Key('ticket_volunteers_scroll_view')), const Offset(0, 260));
      await tester.pumpAndSettle();

      // Display name formatted bold Arial non-all-caps & 12-char capped
      expect(find.text('Reinathan...'), findsOneWidget);
      final nameTxt = tester.widget<Text>(find.text('Reinathan...'));
      expect(nameTxt.style?.fontFamily, 'Arial');
      expect(nameTxt.style?.fontWeight, FontWeight.w700);

      // Borderless white beveled 3D container & >= 46px height
      expect(tester.getSize(chip0).height, greaterThanOrEqualTo(46.0));
      final chipBox = tester.widget<AnimatedContainer>(find.descendant(of: chip0, matching: find.byType(AnimatedContainer)));
      final deco = chipBox.decoration! as BoxDecoration;
      expect(deco.color, Colors.white);
      expect(deco.border, isNull);
      expect(deco.boxShadow, isNotEmpty);

      // Tap first volunteer -> full profile (Bio, Minat, Last Event + 2 Call Block toggles ONLY, NO Hide event!)
      await tester.tap(chip0);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ticket_detail_volunteer_profile_view')), findsOneWidget);
      expect(find.text('Joined in Oktober 2026'), findsOneWidget);
      expect(find.text('Relawan siap bantu warga sekitar.'), findsOneWidget);
      expect(find.textContaining('Evakuasi dan logistik'), findsOneWidget);
      expect(find.text('Last Event'), findsOneWidget);
      expect(find.text('Evakuasi Pohon Tumbang'), findsOneWidget);
      expect(find.byType(TicketProfileRelationToggles), findsOneWidget);
      expect(find.text('Hide event'), findsNothing);
      expect(find.byKey(const Key('ticket_profile_mute_switch')), findsNothing);
      expect(find.text('Block call (This Event)'), findsOneWidget);
      expect(find.text('Block call (All)'), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('ticket_profile_request_count'))).data, '1');
      expect(tester.widget<Text>(find.byKey(const Key('ticket_profile_volunteering_count'))).data, '3');

      await tester.ensureVisible(find.byKey(const Key('volunteer_profile_call_btn')));
      await tester.tap(find.byKey(const Key('volunteer_profile_call_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ticket_detail_voice_call_btn')), findsOneWidget);
      expect(find.byKey(const Key('ticket_detail_video_call_btn')), findsOneWidget);
      expect(find.byIcon(Icons.smartphone_rounded), findsOneWidget);
      expect(find.byIcon(Icons.videocam_rounded), findsOneWidget);

      await tester.tap(find.byKey(const Key('ticket_detail_video_call_btn')));
      await tester.pumpAndSettle();
      expect(startedCalls, [(CallMediaMode.video, 'vol_0')]);

      // Back returns cleanly to Event Detail and WS live-updates volunteer list
      await tester.tap(find.byKey(const Key('ticket_detail_profile_back_btn')));
      await tester.pumpAndSettle();
      sock.emit({
        'type': 'incident.assignment_accepted', 'id': 'INC-VOL-1',
        'accepted_volunteer_ids': ['vol_0', 'vol_new'],
        'accepted_volunteer_profiles': [
          {'user_id': 'vol_0', 'display_name': 'REINATHAN EZKIEL', 'is_online': true},
          {'user_id': 'vol_new', 'display_name': 'Sari Kusuma', 'is_online': true},
        ],
      });
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('volunteer_chip_vol_new')));
      expect(find.byKey(const Key('volunteer_chip_vol_new')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    await verifyForWidth(320);
    await verifyForWidth(360);
  });
}
