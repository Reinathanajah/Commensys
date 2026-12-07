import 'package:commencys/models/incident.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_dialog.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';
import 'package:commencys/widgets/sos/home/home_ticket_front_card.dart';
import 'package:commencys/widgets/sos/home/ticket_pile/laya_confidence_ring.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('HomeTicketFrontCard uses pure black detail chevron and Indonesian categories', (tester) async {
    final inc = Incident.fromMap({
      'id': 'CARD-ID-1',
      'title': 'KEJADIAN MEDIS',
      'description': 'Catatan',
      'category': 'facility',
      'urgency': 'P3',
      'status': 'broadcast',
      'reporter_name': 'Reinathan Ezkhiel',
      'latitude': -6.217,
      'longitude': 106.758,
      'location_name': 'Lokasi belum dikonfirmasi',
      'created_at': '2026-11-18T02:00:00Z',
    });

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomeTicketFrontCard(entry: HomeTicketEntry(incident: inc), index: 0, total: 1))));
    expect(find.text('Fasilitas'), findsOneWidget);
    expect(tester.widget<Text>(find.text('Fasilitas')).style?.color, AppTokens.navyCanvasMid);
    final chevron = tester.widget<Icon>(find.byIcon(Icons.chevron_right_rounded));
    expect(chevron.color, Colors.black);
  });

  testWidgets('HomeTicketDetailDialog renders Typora AI Notes, sanitized italic markdown, borderless actions & animated confidence ring', (tester) async {
    final inc = Incident.fromMap({
      'id': '3d5d25e1',
      'title': 'KEJADIAN MEDIS',
      'description': 'nnknkknkn',
      'category': 'facility',
      'urgency': 'P3',
      'status': 'broadcast',
      'reporter_name': 'Reinathan Ezkhiel',
      'latitude': -6.217,
      'longitude': 106.758,
      'location_name': 'Lokasi belum dikonfirmasi',
      'created_at': '2026-11-18T02:00:00Z',
      'triage_status': 'fallback',
      'ai_confidence': 0.25,
      'ai_suggested_urgency': 'P3',
      'ai_rationale': 'Fallback heuristik (laya_error:http_404): kecocokan kata kunci lokal mengarah ke kategori medical.',
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeTicketDetailDialog(
            entry: HomeTicketEntry(incident: inc),
            userRole: 'reporter',
            onOpenMap: () {},
            onDecision: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Fasilitas'), findsOneWidget);
    expect(tester.widget<Text>(find.text('Fasilitas')).style?.color, AppTokens.navyCanvasMid);
    expect(find.textContaining('P3'), findsNothing);
    expect(find.textContaining('Tersiar ke Relawan'), findsNothing);
    expect(find.textContaining('Koordinasi relawan komunitas'), findsNothing);
    expect(find.text('Broadcasting'), findsOneWidget);
    expect(tester.widget<Text>(find.text('Broadcasting')).style?.color, const Color(0xFFC2410C));
    expect(inc.formattedTicketId, matches(RegExp(r'^#FAS\d{4}RE$')));
    final idFinder = find.text(inc.formattedTicketId);
    expect(idFinder, findsOneWidget);
    expect(tester.widget<Text>(idFinder).style?.fontWeight, FontWeight.w800);
    expect(
      tester.getTopLeft(idFinder).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.text('Broadcasting')).dy),
    );

    final closeBtn = tester.widget<IconButton>(find.byKey(const Key('home_ticket_detail_close_btn')));
    expect(closeBtn.style?.backgroundColor?.resolve({}), Colors.transparent);

    final pinIcon = tester.widget<Icon>(find.byIcon(Icons.location_on_rounded));
    expect(pinIcon.color, AppTokens.navyCanvasMid);
    expect(find.text('Lokasi:'), findsNothing);
    expect(find.text('Jl. Perjuangan, Kel. Kebon Jeruk, Kec. Kebon Jeruk, Kota Jakarta Barat, DKI Jakarta'), findsOneWidget);
    expect(find.textContaining('-6.217'), findsNothing);
    expect(find.textContaining('106.758'), findsNothing);
    expect(find.textContaining('lokasi belum dikonfirmasi'), findsNothing);

    final callRect = tester.getRect(find.byKey(const Key('ticket_detail_call_btn')));
    final profileRect = tester.getRect(find.byKey(const Key('ticket_detail_see_profile_btn')));
    final aiBoxRect = tester.getRect(find.byKey(const Key('laya_ai_rationale_box')));
    expect((callRect.width - profileRect.width).abs(), lessThan(0.01));
    expect(callRect.width / aiBoxRect.width, closeTo(0.4, 0.01));

    expect(find.text('AI Notes'), findsOneWidget);
    expect(tester.widget<Text>(find.text('AI Notes')).style?.color, Colors.black);
    expect(find.text('Heuristik Lokal'), findsOneWidget);
    expect(find.textContaining('laya_error'), findsNothing);
    expect(find.textContaining('Fallback heuristik'), findsNothing);

    final aiBox = tester.widget<Container>(find.byKey(const Key('laya_ai_rationale_box')));
    final aiDeco = aiBox.decoration! as BoxDecoration;
    expect(aiDeco.color, const Color(0xFFEAF3FF));
    expect(aiDeco.border, isNull);
    expect(aiDeco.boxShadow, isNull);

    final rich = tester.widgetList<RichText>(find.byType(RichText)).firstWhere(
      (r) => r.text.toPlainText().contains('Kecocokan kata kunci lokal'),
    );
    final rootSpan = rich.text as TextSpan;
    final medicalSpan = rootSpan.children!.whereType<TextSpan>().firstWhere((s) => s.text == 'medical');
    expect(medicalSpan.style?.fontStyle, FontStyle.italic);

    expect(find.byType(LayaConfidenceRing), findsOneWidget);
    expect(
      tester.getTopLeft(find.byType(LayaConfidenceRing)).dy,
      greaterThan(tester.getBottomLeft(find.byKey(const Key('laya_ai_rationale_box'))).dy),
    );
    expect(find.text('25'), findsOneWidget);
    expect(find.text('/100'), findsOneWidget);

    final mapIcon = tester.widget<Icon>(find.byIcon(Icons.map_rounded));
    expect(mapIcon.color, AppTokens.royalBlueAccent);
    expect(find.text('Buka Peta'), findsOneWidget);
    expect(find.text('Batalkan'), findsOneWidget);
    expect(find.text('Batalkan Tiket'), findsNothing);
    expect(tester.widget<Text>(find.text('Batalkan')).style?.color, AppTokens.p1Fill);

    for (final c in tester.widgetList<Container>(find.byType(Container))) {
      final deco = c.decoration;
      if (deco is BoxDecoration) {
        expect(deco.color, isNot(AppTokens.navyCanvasTop));
        expect(deco.color, isNot(AppTokens.badgeIceTint));
      }
    }
  });

  testWidgets('HomeTicketDetailDialog evaluates Batalkan vs green Ambil and renders Recommended/Not Recommended badge & mini spectrum bar', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final decided = <String>[];
    Incident makeTicket({required String id, required String reporterRef, Map<String, dynamic>? match}) => Incident.fromMap({
      'id': id, 'title': 'Pohon tumbang dekat gerbang', 'description': 'Menutup jalur',
      'category': 'facility', 'urgency': 'P2', 'status': 'broadcast', 'reporter_ref': reporterRef,
      'reporter_name': 'Ahmad Relawan', 'latitude': -6.36, 'longitude': 106.83,
      'created_at': '2026-11-18T02:00:00Z', 'triage_status': 'completed', 'ai_confidence': 0.72,
      if (match != null) 'survey_match': match,
    });

    // 1. Not own ticket + score 0.3407 (0-40%) -> green borderless Ambil + grey Not Recommended + borderless mini bar without "34%"
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (ctx) => ElevatedButton(
      onPressed: () => showHomeTicketDetailDialog(
        ctx,
        entry: HomeTicketEntry(incident: makeTicket(id: 'T-34', reporterRef: 'usr_other', match: {'score': 0.3407, 'recommended': true})),
        userRole: 'reporter', currentUserId: 'usr_me', onDecision: (act) async => decided.add(act),
      ),
      child: const Text('Open'),
    )))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Not Recommended'), findsOneWidget);
    expect(find.textContaining('34%'), findsNothing);
    final badge34 = tester.widget<Container>(find.byKey(const Key('ticket_detail_recommendation_badge'))).decoration! as BoxDecoration;
    expect(badge34.color, const Color(0xFF64748B));
    expect(badge34.border, isNull);
    final bar34 = tester.widget<Container>(find.byKey(const Key('ticket_detail_recommendation_bar'))).decoration! as BoxDecoration;
    expect(bar34.border, isNull);
    expect(find.byKey(const Key('home_ticket_detail_cancel_btn')), findsNothing);
    final takeBtn = tester.widget<TextButton>(find.byKey(const Key('home_ticket_detail_take_btn')));
    expect(takeBtn.style?.backgroundColor?.resolve({}), Colors.transparent);
    expect(tester.widget<Text>(find.text('Ambil')).style?.color, const Color(0xFF15803D));
    await tester.tap(find.byKey(const Key('home_ticket_detail_take_btn')));
    await tester.pumpAndSettle();
    expect(decided, ['accept']);

    // 2. Boundary 0.40 -> still grey Not Recommended with mini bar
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomeTicketDetailDialog(
      entry: HomeTicketEntry(incident: makeTicket(id: 'T-40', reporterRef: 'usr_other', match: {'score': 0.40})),
      userRole: 'reporter', currentUserId: 'usr_me', onDecision: (_) async {},
    ))));
    await tester.pumpAndSettle();
    expect(find.text('Not Recommended'), findsOneWidget);
    expect(find.byKey(const Key('ticket_detail_recommendation_bar')), findsOneWidget);

    // 3. No score at all -> grey Not Recommended and zero progress bar
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomeTicketDetailDialog(
      entry: HomeTicketEntry(incident: makeTicket(id: 'T-NULL', reporterRef: 'usr_other')),
      userRole: 'reporter', currentUserId: 'usr_me', onDecision: (_) async {},
    ))));
    await tester.pumpAndSettle();
    expect(find.text('Not Recommended'), findsOneWidget);
    expect(find.byKey(const Key('ticket_detail_recommendation_bar')), findsNothing);

    // 4. Own ticket + score 0.65 (> 40%) -> red Batalkan + blue Recommended + mini bar without "65%"
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomeTicketDetailDialog(
      entry: HomeTicketEntry(incident: makeTicket(id: 'T-65', reporterRef: 'usr_me', match: {'score': 0.65, 'recommended': true})),
      userRole: 'reporter', currentUserId: 'usr_me', onDecision: (_) async {},
    ))));
    await tester.pumpAndSettle();
    expect(find.text('Recommended'), findsOneWidget);
    expect(find.textContaining('65%'), findsNothing);
    final badge65 = tester.widget<Container>(find.byKey(const Key('ticket_detail_recommendation_badge'))).decoration! as BoxDecoration;
    expect(badge65.color, AppTokens.royalBlueAccent);
    expect(badge65.border, isNull);
    expect(find.byKey(const Key('ticket_detail_recommendation_bar')), findsOneWidget);
    expect(find.byKey(const Key('home_ticket_detail_cancel_btn')), findsOneWidget);
    expect(find.byKey(const Key('home_ticket_detail_take_btn')), findsNothing);

    // Priority badge check directly below recommendation badge + progress bar across P1..P4
    Future<void> verifyPriority(String rawUrgency, String expectedLabel, Color expectedColor) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomeTicketDetailDialog(
        entry: HomeTicketEntry(incident: makeTicket(id: 'T-$rawUrgency', reporterRef: 'usr_me', match: {'score': 0.55}).copyWith(urgency: rawUrgency)),
        userRole: 'reporter', currentUserId: 'usr_me', onDecision: (_) async {},
      ))));
      await tester.pumpAndSettle();
      final prioFinder = find.byKey(const Key('ticket_detail_priority_badge'));
      expect(prioFinder, findsOneWidget);
      expect(tester.getTopLeft(prioFinder).dy, greaterThan(tester.getBottomLeft(find.byKey(const Key('ticket_detail_recommendation_bar'))).dy));
      final prioDeco = tester.widget<Container>(prioFinder).decoration! as BoxDecoration;
      expect(prioDeco.color, expectedColor);
      expect(prioDeco.border, isNull);
      final prioTxt = tester.widget<Text>(find.descendant(of: prioFinder, matching: find.byType(Text)));
      expect(prioTxt.data, expectedLabel);
      expect(prioTxt.style?.color, Colors.white);
      expect(find.textContaining(rawUrgency), findsNothing);
    }

    await verifyPriority('P1', 'Darurat', const Color(0xFFDC2626));
    await verifyPriority('P2', 'Moderate', const Color(0xFFC94A0A));
    await verifyPriority('P3', 'Normal', const Color(0xFF188642));
    await verifyPriority('P4', 'Lainnya', const Color(0xFF64748B));
  });
}
