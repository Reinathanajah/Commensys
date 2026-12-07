import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/offline/offline_submission_queue.dart';
import 'package:commencys/services/websocket_service.dart';
import 'package:commencys/shell/app_shell_reporter_view.dart';
import 'package:commencys/shell/app_shell_services.dart';
import 'package:commencys/widgets/hud/hud_mode_switcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../Test_Support/flutter/fake_ws_channel.dart';
import 'device_family_matrix.dart';

void main() {
  testWidgets('AppShell Reporter tabs & Volunteer surface stay overflow-free and non-overlapping across 5 device families', (tester) async {
    final (api, auth) = await buildResponsiveAuthFixture(role: 'volunteer');
    final loc = ResponsiveStubLocation();
    final socket = CoordinationSocket(channelFactory: (_) => FakeWebSocketChannel());
    final liveLoc = LiveLocationController(locationService: loc, api: api, authSession: auth, enablePositionStream: false);
    final services = AppShellServices(
      location: loc, api: api, socket: socket, authSession: auth,
      liveLocation: liveLoc, offlineQueue: OfflineSubmissionQueue(api: api),
    );
    final audit = ResponsiveAuditCollector();
    var tornDown = false;
    void cleanupServices() {
      if (tornDown) return;
      tornDown = true;
      services.dispose();
      liveLoc.dispose();
      socket.dispose();
    }
    addTearDown(() {
      cleanupServices();
      auth.dispose();
      api.dispose();
      resetDeviceProfile(tester);
    });

    final profiles = [...kFourPlusDeviceFamilies, kZoomedCompactPhone];
    for (final profile in profiles) {
      await configureDeviceProfile(tester, profile);

      for (final tab in [0, 1, 2, 3, 4]) {
        final ctx = 'ReporterTab($tab)@${profile.name}';
        await tester.pumpWidget(wrapWithProfile(
          profile,
          AppShellReporterView(
            key: ValueKey('shell_${profile.name}_tab_$tab'),
            index: tab,
            onTabSelected: (_) {},
            services: services,
            onSignOut: () {},
          ),
        ));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        audit.recordFlutterErrors(tester, ctx);

        if (tab == 0) {
          final isDesktop = profile.logicalSize.width >= 1024;
          audit.checkCondition(
            isDesktop ? find.byType(NavigationRail).evaluate().isNotEmpty : find.byType(NavigationBar).evaluate().isNotEmpty,
            '[$ctx] expected ${isDesktop ? 'NavigationRail' : 'NavigationBar'} at width=${profile.logicalSize.width}',
          );
          if (!isDesktop) {
            final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
            audit.checkCondition(
              nav.backgroundColor == Colors.white &&
                  nav.indicatorColor == Colors.transparent &&
                  nav.labelBehavior == NavigationDestinationLabelBehavior.alwaysHide,
              '[$ctx] expected white label-free NavigationBar with transparent indicator',
            );
          }
        }

        if (tab == 2) {
          final greetingFinder = find.byKey(const Key('home_profile_greeting_card'));
          final avatarFinder = find.byKey(const Key('home_profile_avatar_btn'));
          final greetingRect = tester.getRect(greetingFinder);
          audit.checkTapTargetAtLeast44(tester, avatarFinder, ctx, label: 'Homepage centered avatar');
          audit.checkCondition(
            greetingRect.top >= profile.viewPadding.top - 0.5,
            '[$ctx] Homepage Segment 1 top (${greetingRect.top}) intrudes into viewPadding.top (${profile.viewPadding.top})',
          );
          audit.checkCondition(
            find.textContaining('Hi,').evaluate().isNotEmpty && find.textContaining('Joined in').evaluate().isNotEmpty,
            '[$ctx] expected centered greeting and Joined in text inside Segment 1',
          );

          final ticketFront = find.byKey(const Key('home_ticket_front_card_inc-resp-1'));
          if (ticketFront.evaluate().isNotEmpty) {
            await tester.ensureVisible(ticketFront.first);
            await tester.tap(ticketFront.first);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 280));
            audit.recordFlutterErrors(tester, 'HomeTicketDialog@${profile.name}');
            audit.checkCondition(
              find.byWidgetPredicate((w) => w is Text && RegExp(r'^#[A-Z]{3}\d{4}[A-Z]{2}$').hasMatch(w.data ?? '')).evaluate().isNotEmpty,
              '[HomeTicketDialog@${profile.name}] detail dialog missing normalized #CCC1234XX ticket ID',
            );
            final closeBtn = find.byTooltip('Tutup');
            if (closeBtn.evaluate().isNotEmpty) {
              await tester.tap(closeBtn.first);
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 250));
            }
          }

          final calFinder = find.byKey(const Key('home_activity_calendar_section'));
          audit.checkCondition(
            calFinder.evaluate().isNotEmpty,
            '[$ctx] missing HomeActivityCalendarSection',
          );
          if (calFinder.evaluate().isNotEmpty) {
            await tester.ensureVisible(calFinder.first);
            await tester.pump();
            audit.recordFlutterErrors(tester, 'HomeCalendar@${profile.name}');
            final day15 = find.byKey(const Key('home_calendar_day_2026-11-15'));
            if (day15.evaluate().isNotEmpty) {
              await tester.ensureVisible(day15.first);
              await tester.tap(day15.first);
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 250));
              audit.recordFlutterErrors(tester, 'HomeCalendarDay15@${profile.name}');
            }
          }

          final statsFinder = find.byKey(const Key('home_activity_stats_section'));
          audit.checkCondition(
            statsFinder.evaluate().isNotEmpty,
            '[$ctx] missing HomeActivityStatsSection',
          );
          if (statsFinder.evaluate().isNotEmpty) {
            await tester.ensureVisible(statsFinder.first);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 560));
            audit.recordFlutterErrors(tester, 'HomeStats@${profile.name}');
          }

          final formTab = find.descendant(of: find.byType(HudModeSwitcher), matching: find.text('Laporan'));
          if (formTab.evaluate().isNotEmpty) {
            await tester.ensureVisible(formTab.first);
            await tester.tap(formTab.first);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 250));
            audit.recordFlutterErrors(tester, 'SosFormDrawer@${profile.name}');
          }
          final commTab = find.descendant(of: find.byType(HudModeSwitcher), matching: find.textContaining('Warga'));
          if (commTab.evaluate().isNotEmpty) {
            await tester.ensureVisible(commTab.first);
            await tester.tap(commTab.first);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 250));
            audit.recordFlutterErrors(tester, 'SosCommunityDrawer@${profile.name}');
          }
        }
      }
    }

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    cleanupServices();
    expect(audit.failures, isEmpty, reason: audit.failures.join('\n'));
  });
}
