import 'package:commencys/models/assignment_offer.dart';
import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/sos_screen.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/widgets/alerts/alerts_list_view.dart';
import 'package:commencys/widgets/hud/hud_mode_switcher.dart';
import 'package:commencys/widgets/profile/commensys_avatar.dart';
import 'package:commencys/widgets/receipt/voice_note_waveform.dart';
import 'package:commencys/widgets/sos/home/home_profile_greeting_card.dart';
import 'package:commencys/widgets/sos/home/home_see_ticket_pile.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_dialog.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';
import 'package:commencys/widgets/sos/sos_account_modal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../Test_Support/flutter/auth_report_fakes.dart';

Incident _sampleIncident({
  required String id,
  required String reporterName,
  required String urgency,
  required String category,
  required String status,
  String triageStatus = 'completed',
  String? photoUrl,
  String? voiceUrl,
}) {
  return Incident.fromMap({
    'id': id,
    'title': 'Insiden $id',
    'description': 'Deskripsi $id',
    'category': category,
    'urgency': urgency,
    'status': status,
    'reporter_name': reporterName,
    'latitude': -6.364,
    'longitude': 106.828,
    'location_name': 'Depok',
    'created_at': '2026-11-18T03:00:00Z',
    'triage_status': triageStatus,
    if (photoUrl != null) 'photo_url': photoUrl,
    if (voiceUrl != null) 'voice_url': voiceUrl,
    'is_voice_note': voiceUrl != null,
  });
}

void main() {
  testWidgets('HomeProfileGreetingCard renders centered enlarged avatar, greeting & Joined in without box or removed controls', (tester) async {
    var tappedAccount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: const Color(0xFF0A1938),
          body: SizedBox(
            width: 390,
            child: HomeProfileGreetingCard(
              displayName: 'Reinathan Ezkhiel',
              identityKey: 'usr_1',
              createdAt: '2026-11-01T08:00:00Z',
              onAccountTap: () => tappedAccount++,
            ),
          ),
        ),
      ),
    );

    final cardFinder = find.byKey(const Key('home_profile_greeting_card'));
    expect(cardFinder, findsOneWidget);
    expect(find.descendant(of: cardFinder, matching: find.byType(Container)), findsWidgets);
    for (final c in tester.widgetList<Container>(find.descendant(of: cardFinder, matching: find.byType(Container)))) {
      final deco = c.decoration;
      if (deco is BoxDecoration && deco.shape != BoxShape.circle) {
        fail('Expected zero rectangular outer box/badge inside HomeProfileGreetingCard, found $deco');
      }
    }

    final avatar = tester.widget<CommensysAvatar>(find.byType(CommensysAvatar));
    expect(avatar.size, closeTo(50.4, 0.01));
    final avatarRect = tester.getRect(find.byKey(const Key('home_profile_avatar_btn')));
    final nameRect = tester.getRect(find.text('Hi, Reinathan Ezkhiel'));
    final joinedRect = tester.getRect(find.text('Joined in November 2026'));
    expect(avatarRect.bottom, lessThan(nameRect.top));
    expect(nameRect.bottom, lessThan(joinedRect.top));
    expect((avatarRect.center.dx - nameRect.center.dx).abs(), lessThanOrEqualTo(2.0));
    expect((nameRect.center.dx - joinedRect.center.dx).abs(), lessThanOrEqualTo(2.0));

    expect(find.byIcon(Icons.mic_rounded), findsNothing);
    expect(find.byIcon(Icons.settings_rounded), findsNothing);
    expect(find.byIcon(Icons.menu_rounded), findsNothing);
    expect(find.byIcon(Icons.location_on_rounded), findsNothing);
    expect(find.byType(HudModeSwitcher), findsNothing);

    await tester.tap(find.byKey(const Key('home_profile_avatar_btn')));
    expect(tappedAccount, 1);
  });

  testWidgets('SosScreen omits SidebarDrawer inheritance and routes avatar & empty ticket actions cleanly', (tester) async {
    final state = <String, dynamic>{};
    final api = buildStatefulFakeApi(state);
    final auth = AuthSessionService(api: api, inMemoryOnly: true);
    await auth.signIn(username: 'wahibjosh', password: 'joshwahib');
    addTearDown(() { auth.dispose(); api.dispose(); });

    await tester.pumpWidget(MaterialApp(home: SosScreen(api: api, authSession: auth)));
    await tester.pump(const Duration(milliseconds: 250));

    expect(tester.widget<Scaffold>(find.byType(Scaffold).first).drawer, isNull);
    expect(find.byIcon(Icons.mic_rounded), findsNothing);
    expect(find.byIcon(Icons.settings_rounded), findsNothing);
    expect(find.byIcon(Icons.menu_rounded), findsNothing);
    expect(find.byIcon(Icons.location_on_rounded), findsNothing);
    expect(find.byType(HudModeSwitcher), findsNothing);

    await tester.tap(find.byKey(const Key('home_profile_avatar_btn')));
    await tester.pumpAndSettle();
    expect(find.byType(SosAccountModal), findsOneWidget);
    await tester.ensureVisible(find.text('Back'));
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(SosAccountModal), findsNothing);

    expect(find.byKey(const Key('home_empty_dashed_box')), findsOneWidget);
    expect(find.textContaining('Belum ada tiket'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Lapor'), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('home_inform_event_box')));
    await tester.tap(find.byKey(const Key('home_inform_event_box')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('inform_event_step_0')), findsOneWidget);
    expect(find.text('Tahap 1 dari 2'), findsNothing);
  });

  testWidgets('HomeSeeTicketPile cycles stacked tickets & opens uniform media + box-free voice detail dialog', (tester) async {
    final inc1 = _sampleIncident(
      id: 'T1', reporterName: 'Budi Santoso', urgency: 'P1', category: 'medical',
      status: 'offered', photoUrl: 'assets/images/commensys_logo.png', voiceUrl: 'http://127.0.0.1:8000/api/media/v1.wav',
    );
    final inc2 = _sampleIncident(id: 'T2', reporterName: 'Siti Aminah', urgency: 'P2', category: 'fire', status: 'broadcast', triageStatus: 'pending');
    final inc3 = _sampleIncident(id: 'T3', reporterName: 'Rafi Akbar', urgency: 'P3', category: 'security', status: 'acknowledged');

    final entries = mergeHomeTicketEntries(
      [inc1, inc2, inc3],
      [AssignmentOffer(id: 'off1', incidentId: 'T1', volunteerRef: 'vol1', offeredAt: DateTime.utc(2026, 11, 18), incident: inc1, distanceM: 320, etaMinutes: 4)],
    );
    final decisions = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: const Color(0xFF0A1938),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: HomeSeeTicketPile(
              entries: entries,
              isLoading: false,
              userRole: 'volunteer',
              onRefresh: () {},
              onOpenMap: () {},
              onDecision: (e, act) async => decisions.add('${e.incident.id}:$act'),
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('home_see_ticket_box')), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('Budi Santoso'), findsOneWidget);
    expect(find.text('Medis'), findsOneWidget);
    expect(find.text('P1 · medical'), findsNothing);
    expect(find.text('1/3'), findsNothing);

    await tester.tap(find.byKey(const Key('home_pile_down_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Siti Aminah'), findsOneWidget);

    await tester.tap(find.byKey(const Key('home_pile_up_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Budi Santoso'), findsOneWidget);

    await tester.tap(find.byKey(const Key('home_ticket_front_card_T1')));
    await tester.pumpAndSettle();

    expect(inc1.formattedTicketId, matches(RegExp(r'^#MED\d{4}BU$')));
    expect(find.text(inc1.formattedTicketId), findsOneWidget);
    expect(find.byKey(const Key('home_ticket_photo_T1')), findsOneWidget);
    expect(find.byType(VoiceNoteWaveformRow), findsOneWidget);
    expect(find.byKey(const Key('laya-triage-result')), findsOneWidget);
    expect(find.text('Terima'), findsOneWidget);
    expect(find.text('Tolak'), findsOneWidget);

    await tester.tap(find.text('Terima'));
    await tester.pumpAndSettle();
    expect(decisions, ['T1:accept']);
  });

  testWidgets('Broadcasting status omits progress bar on Homepage & Alerts while stripping Lokasi suffix', (tester) async {
    final broadcastInc = Incident.fromMap({
      'id': 'LAI1904HE',
      'title': 'Dahan Pohon Menjuntai · Lokasi 19.4',
      'description': 'Ranting menyentuh kabel.',
      'category': 'other',
      'urgency': 'P4',
      'status': 'broadcast',
      'reporter_name': 'Hendra Wijaya',
      'latitude': -6.368,
      'longitude': 106.822,
      'location_name': 'taman kelurahan beji',
      'created_at': '2026-11-19T03:32:00Z',
    });
    final offeredInc = _sampleIncident(id: 'OFF1', reporterName: 'Dewi', urgency: 'P2', category: 'medical', status: 'offered');
    final resolvedInc = _sampleIncident(id: 'RES1', reporterName: 'Raka', urgency: 'P3', category: 'facility', status: 'resolved');

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AlertsListView(
          loading: false,
          items: [broadcastInc, offeredInc, resolvedInc],
          isVolunteer: false,
          onRefresh: () async {},
          onAccept: (_) {},
          onReject: (_) {},
          onResolve: (_) {},
        ),
      ),
    ));
    expect(find.text('Dahan Pohon Menjuntai'), findsOneWidget);
    expect(find.textContaining('Lokasi 19.4'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HomeTicketDetailDialog(entry: HomeTicketEntry(incident: broadcastInc), userRole: 'volunteer'),
      ),
    ));
    final expectedClock = '${broadcastInc.createdAt.toLocal().hour.toString().padLeft(2, '0')}:${broadcastInc.createdAt.toLocal().minute.toString().padLeft(2, '0')}';
    expect(find.text('Dahan Pohon Menjuntai'), findsOneWidget);
    expect(find.textContaining('Lokasi 19.4'), findsNothing);
    expect(find.text(expectedClock), findsOneWidget);
    expect(find.textContaining('WIB'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });
}
