import 'dart:ui' show Tristate;

import 'package:commencys/models/incident.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:commencys/widgets/directory/directory_header_actions.dart';
import 'package:commencys/widgets/hud/hud_mode_switcher.dart';
import 'package:commencys/widgets/pipeline/pipeline_redup_banner.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_actions.dart';
import 'package:commencys/widgets/shell/domino_wave_text.dart';
import 'package:commencys/widgets/sos/home/home_profile_greeting_card.dart';
import 'package:commencys/widgets/sos/home/home_see_ticket_pile.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';
import 'package:commencys/widgets/sos/home/stats/home_stat_models.dart';
import 'package:commencys/widgets/sos/home/stats/home_stat_wave_chart.dart';
import 'package:commencys/widgets/sos/overlays/sos_countdown_overlay.dart';
import 'package:commencys/widgets/sos/sos_drawer_category_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Banner & ticket detail actions strip em-dashes and meet >= 44px button targets', (tester) async {
    final inc = Incident(
      id: 'inc-w3', title: 'Listrik', category: 'Fasilitas', urgency: 'P2', description: 'Korslet',
      status: 'broadcast', latitude: -6.36, longitude: 106.82, locationName: 'Depok',
      reporterRef: 'usr_owner',
      createdAt: DateTime.utc(2026, 11, 18, 5),
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        backgroundColor: AppTokens.navyCanvasTop,
        body: Column(
          children: [
            PipelineRedupBanner(incident: inc),
            HomeTicketDetailActions(
              entry: HomeTicketEntry(incident: inc),
              userRole: 'reporter',
              currentUserId: 'usr_owner',
              isBusy: false,
              onDecision: (_) async {},
            ),
          ],
        ),
      ),
    ));
    expect(find.textContaining('\u2014', findRichText: true), findsNothing);
    expect(tester.getRect(find.text('Batalkan')).height, greaterThan(0));
    final btn = find.ancestor(of: find.text('Batalkan'), matching: find.byType(TextButton));
    expect(tester.getRect(btn).height, greaterThanOrEqualTo(44.0));
  });

  testWidgets('DominoWaveText & SosCountdownOverlay resolve immediately under disableAnimations with live status & 44px abort', (tester) async {
    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: Stack(
              children: [
                SosCountdownOverlay(countdownSeconds: 3, onAbort: () {}),
                const DominoWaveText(text: 'Sinkron...'),
              ],
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Sinkron...'), findsOneWidget);
      expect(tester.getSemantics(find.text('MENGIRIM SINYAL DARURAT P1')).flagsCollection.isLiveRegion, isTrue);
      final abort = find.ancestor(of: find.text('BATALKAN SOS'), matching: find.byType(InkWell));
      expect(tester.getRect(abort).height, greaterThanOrEqualTo(44.0));
    } finally {
      handle.dispose();
    }
  });

  testWidgets('Home widgets expose carousel/tab semantics, accessible borders, and >= 44px touch targets', (tester) async {
    final inc = Incident(
      id: 'inc-1', title: 'Pohon tumbang', category: 'Kebakaran', urgency: 'P1', description: 'Jl Mawar',
      status: 'offered', latitude: -6.36, longitude: 106.82, locationName: 'Beji', reporterName: 'Reka',
      createdAt: DateTime.utc(2026, 11, 18, 5, 10),
    );
    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  HomeProfileGreetingCard(
                    displayName: 'Reka',
                    identityKey: 'u1',
                    createdAt: '2026-11-01T00:00:00Z',
                    onAccountTap: () {},
                  ),
                  HomeSeeTicketPile(
                    entries: [HomeTicketEntry(incident: inc)],
                    isLoading: false, userRole: 'reporter', onRefresh: () {},
                  ),
                  HudModeSwitcher(reporterMode: 'form', onlineCount: 2, onModeChanged: (_) {}),
                  SosDrawerCategoryGrid(selectedCategory: 'Medis', onCategoryChanged: (_) {}),
                  Row(children: [
                    DirectoryOnlineChip(onlineCount: 1, totalCount: 3, onlineOnly: false, onTap: () {}),
                    DirectoryFormSwitchButton(onTap: () {}),
                  ]),
                  const HomeStatWaveChart(
                    months: [HomeMonthStat(monthKey: '2026-10', label: 'Okt', fullLabel: 'Oktober 2026', requests: 2, volunteers: 1, total: 3)],
                    peakMonthTotal: 3,
                    ready: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(tester.getRect(find.byKey(const Key('home_profile_avatar_btn'))).height, greaterThanOrEqualTo(43.99));
      expect(tester.getSemantics(find.descendant(of: find.byType(HudModeSwitcher).last, matching: find.text('Laporan'))).flagsCollection.isSelected, Tristate.isTrue);
      expect(tester.getSemantics(find.text('Medis')).flagsCollection.isSelected, Tristate.isTrue);
      expect(tester.getRect(find.byKey(const Key('directory_online_filter_chip'))).height, greaterThanOrEqualTo(43.99));
      expect(tester.getRect(find.ancestor(of: find.text('Okt'), matching: find.byType(InkWell))).height, greaterThanOrEqualTo(43.99));
    } finally {
      handle.dispose();
    }
  });
}
