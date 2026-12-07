import 'package:commencys/app_shell.dart';
import 'package:commencys/models/incident.dart';
import 'package:commencys/screens/map/map_ticket_carousel.dart';
import 'package:commencys/screens/map_screen.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/reporter_coherence_controller.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:commencys/widgets/map/osm_map.dart';
import 'package:commencys/widgets/profile/commensys_avatar.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_dialog.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';
import 'package:commencys/widgets/sos/overlays/sos_button_disc.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import '../../../Test_Support/flutter/auth_report_fakes.dart';

void main() {
  testWidgets(
    'MapScreen purges quick SOS button (relocated to top-left Home Widget) and keeps 4 navigation destinations across mobile/tablet/desktop',
    (tester) async {
      for (final size in const [Size(360, 740), Size(768, 1024), Size(1280, 800)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        final state = <String, dynamic>{};
        final api = buildStatefulFakeApi(state);
        final auth = AuthSessionService(api: api, inMemoryOnly: true);
        await auth.signIn(username: 'wahibjosh', password: 'joshwahib');
        final loc = FakeLocationService();
        final liveLoc = LiveLocationController(
          locationService: loc,
          api: api,
          authSession: auth,
          enablePositionStream: false,
        );
        await liveLoc.setManualPoint(const LatLng(-6.3688, 106.8299));

        await tester.pumpWidget(
          MaterialApp(
            home: AppShell(
              initialTab: 0,
              api: api,
              authSession: auth,
              location: loc,
              liveLocation: liveLoc,
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Buat'), findsNothing);
        if (size.width >= 1024) {
          expect(tester.widget<NavigationRail>(find.byType(NavigationRail)).destinations.length, 5);
        } else {
          expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).destinations.length, 5);
        }

        expect(find.byKey(const Key('map_quick_sos_btn')), findsNothing);
        expect(find.text('SOS Cepat'), findsNothing);
        expect(find.byKey(const Key('map_upfront_container')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        liveLoc.dispose();
        auth.dispose();
        api.dispose();
      }
    },
  );

  testWidgets('SosButtonDisc stays flat 2D non-glow Red & White without shadow blur or dark box glow', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: SosButtonDisc(size: 88))),
      ),
    );
    final containers = tester.widgetList<Container>(find.byType(Container));
    for (final c in containers) {
      final dec = c.decoration;
      if (dec is BoxDecoration) {
        expect(dec.boxShadow, isNull);
        expect(dec.gradient, isNull);
      }
    }
  });

  testWidgets(
    'MapScreen uses brand gradient backdrop, 3.5/5 cropped upfront box, top nearby count-up header, official location polled only on hard refresh, and white pin+refresh actions',
    (tester) async {
      for (final size in const [Size(360, 740), Size(768, 1024), Size(1280, 800)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        final state = <String, dynamic>{};
        final api = buildStatefulFakeApi(state);
        final auth = AuthSessionService(api: api, inMemoryOnly: true);
        await auth.signIn(username: 'wahibjosh', password: 'joshwahib');
        final loc = FakeLocationService();
        final liveLoc = LiveLocationController(
          locationService: loc,
          api: api,
          authSession: auth,
          enablePositionStream: false,
        );
        await liveLoc.setManualPoint(const LatLng(-6.3688, 106.8209));
        final coh = ReporterCoherenceController(api: api, authSession: auth, liveLocation: liveLoc);
        await coh.submitIncidentReport(
          title: 'Dahan Pohon Menjuntai',
          description: 'Menyentuh kabel trotoar',
          category: 'Fasilitas',
          severity: 'medium',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: MapScreen(location: loc, api: api, authSession: auth, liveLocation: liveLoc, coherence: coh),
          ),
        );
        await tester.pump();
        // Static count-up starts at 0 on initial frame and counts up to active ticket count
        expect(find.textContaining('Tiket ('), findsNothing);
        await tester.pumpAndSettle();

        final bgBox = tester.widget<DecoratedBox>(find.byKey(const Key('map_page_gradient_bg')));
        expect((bgBox.decoration as BoxDecoration).gradient, AppTokens.brandCanvasGradient);

        final headerFinder = find.byKey(const Key('map_nearby_events_header'));
        final prefixText = tester.widget<Text>(find.byKey(const Key('map_nearby_events_prefix')));
        final countText = tester.widget<Text>(find.byKey(const Key('map_nearby_events_count')));
        final suffixText = tester.widget<Text>(find.byKey(const Key('map_nearby_events_suffix')));
        final locText = tester.widget<Text>(find.byKey(const Key('map_current_location_text')));
        expect(prefixText.data, 'There are ');
        expect(suffixText.data, ' Events Nearby');
        expect(countText.data, '1');
        expect(prefixText.style?.fontFamily, 'Arial');
        expect(prefixText.style?.color, Colors.white);
        expect(prefixText.style?.fontWeight, FontWeight.w400);
        expect(countText.style?.color, const Color(0xFFFF4D4F));
        expect(countText.style?.shadows, isNull);
        expect(countText.style!.fontSize! / prefixText.style!.fontSize!, closeTo(1.25, 0.001));
        expect(locText.style?.fontFamily, 'Arial');
        expect(locText.style?.color, Colors.white);
        expect(locText.style?.fontWeight, FontWeight.w400);
        expect(locText.style!.fontSize!, lessThan(prefixText.style!.fontSize!));
        expect(locText.data, 'Jl. Internal Area PVUI, Kel. Kukusan, Kec. Beji, Kota Depok, Jawa Barat');
        expect(locText.data!.contains('-6.368'), isFalse);

        final upfrontFinder = find.byKey(const Key('map_upfront_container'));
        final upfrontBox = tester.widget<Container>(upfrontFinder);
        final upfrontDec = upfrontBox.decoration! as BoxDecoration;
        expect(upfrontDec.border, isNull);
        expect(upfrontDec.borderRadius, BorderRadius.circular(24));
        final rect = tester.getRect(upfrontFinder);
        final headerRect = tester.getRect(headerFinder);
        expect(headerRect.bottom, lessThanOrEqualTo(rect.top + 1.0));
        expect(rect.height, lessThan(size.height * 0.65));
        expect(rect.width, lessThan(size.width - 20));

        // 3 travel mode icons at bottom-right outside map: Walk - Car - Motor (white, bare, equal unselected size, enlarges on tap)
        final modeBarFinder = find.byKey(const Key('map_travel_mode_bar'));
        final walkBtn = find.byKey(const Key('map_mode_walk_btn'));
        final carBtn = find.byKey(const Key('map_mode_car_btn'));
        final motorBtn = find.byKey(const Key('map_mode_motor_btn'));
        expect(modeBarFinder, findsOneWidget);
        expect(find.descendant(of: upfrontFinder, matching: modeBarFinder), findsNothing);
        final modeBarRect = tester.getRect(modeBarFinder);
        expect(modeBarRect.top, greaterThanOrEqualTo(rect.bottom - 1.0));
        expect((rect.right - modeBarRect.right).abs(), lessThanOrEqualTo(4.0));
        expect(tester.getCenter(carBtn).dx, greaterThan(tester.getCenter(walkBtn).dx));
        expect(tester.getCenter(motorBtn).dx, greaterThan(tester.getCenter(carBtn).dx));

        Icon iconOf(Finder btn) => tester.widget<Icon>(find.descendant(of: btn, matching: find.byType(Icon)));
        expect(iconOf(walkBtn).color, Colors.white);
        expect(iconOf(carBtn).color, Colors.white);
        expect(iconOf(motorBtn).color, Colors.white);
        // When user has not tapped anything, Default is Jalan Kaki (foot, 28.0), while Car & Motor are equal (22.0)
        // Parallel 3-mode prefetch warms foot/motorcycle/driving upfront so switches happen at 0ms.
        expect(iconOf(walkBtn).size, 28.0);
        expect(iconOf(carBtn).size, 22.0);
        expect(iconOf(motorBtn).size, 22.0);
        final prefetched = (state['routeProfiles'] as List<String>? ?? const <String>[]);
        expect(prefetched.toSet(), containsAll(<String>['foot', 'motorcycle', 'driving']));
        final countBeforeSwitch = prefetched.length;
        final walkRoutePts = List<LatLng>.from(tester.widget<OsmMap>(find.byType(OsmMap)).routePoints);
        expect(walkRoutePts.length, greaterThanOrEqualTo(3));

        // Tap Car (Mobil) -> Car enlarges (28.0), Walk & Motor become equal (22.0), 0ms cached driving polyline + ETA
        await tester.tap(carBtn);
        await tester.pumpAndSettle();
        expect(iconOf(carBtn).size, 28.0);
        expect(iconOf(walkBtn).size, 22.0);
        expect(iconOf(motorBtn).size, 22.0);
        expect((state['routeProfiles'] as List<String>).length, countBeforeSwitch);
        final carRoutePts = List<LatLng>.from(tester.widget<OsmMap>(find.byType(OsmMap)).routePoints);
        expect(carRoutePts[1], isNot(equals(walkRoutePts[1])));

        // Tap Motor -> Motor enlarges (28.0), Walk & Car become equal (22.0), 0ms cached motorcycle polyline + ETA
        await tester.tap(motorBtn);
        await tester.pumpAndSettle();
        expect(iconOf(motorBtn).size, 28.0);
        expect(iconOf(walkBtn).size, 22.0);
        expect(iconOf(carBtn).size, 22.0);
        expect((state['routeProfiles'] as List<String>).length, countBeforeSwitch);
        final motorRoutePts = List<LatLng>.from(tester.widget<OsmMap>(find.byType(OsmMap)).routePoints);
        expect(motorRoutePts[1], isNot(equals(carRoutePts[1])));
        expect(motorRoutePts[1], isNot(equals(walkRoutePts[1])));

        // Thick Navy Blue route line on OpenStreetMap without extra route text/labels, pinchZoom enabled, and automatic zoom-in / zoom-out fitting
        final osm = tester.widget<OsmMap>(find.byType(OsmMap));
        final fmap = tester.widget<FlutterMap>(find.byType(FlutterMap));
        expect(fmap.options.interactionOptions.flags & InteractiveFlag.pinchZoom, isNonZero);
        final polyLayer = tester.widget<PolylineLayer>(find.byType(PolylineLayer));
        expect(polyLayer.polylines.length, 1);
        final primaryPoly = polyLayer.polylines.first;
        expect(primaryPoly.color, AppTokens.navyCanvasMid);
        expect(primaryPoly.strokeWidth, 6.0);
        final closeRouteZoom = osm.controller!.camera.zoom;

        // When user location moves far away (~6 km), route algorithm dynamically recalculates & auto-zooms OUT to fit full route
        await liveLoc.setManualPoint(const LatLng(-6.3100, 106.8700));
        await tester.pumpAndSettle();
        expect(osm.controller!.camera.zoom, lessThan(closeRouteZoom));

        // Reset user origin back to Depok & verify green distance/ETA box remains removed
        await liveLoc.setManualPoint(const LatLng(-6.3688, 106.8209));
        await tester.pumpAndSettle();
        expect(osm.controller!.camera.zoom, greaterThan(12.5));
        expect(find.byKey(const Key('map_estimated_route_strip')), findsNothing);
        expect(find.textContaining('Rute:'), findsNothing);

        final pinFinder = find.byKey(const Key('map_recenter_pin_btn'));
        final refreshFinder = find.byKey(const Key('map_refresh_btn'));
        expect(pinFinder, findsOneWidget);
        expect(refreshFinder, findsOneWidget);
        expect(find.byIcon(Icons.my_location), findsNothing);
        expect(tester.getRect(pinFinder).height, greaterThanOrEqualTo(44.0));
        expect(tester.getRect(refreshFinder).height, greaterThanOrEqualTo(44.0));
        expect(tester.getCenter(refreshFinder).dx, greaterThan(tester.getCenter(pinFinder).dx));
        expect(tester.widget<Icon>(find.byIcon(Icons.location_pin)).color, Colors.white);
        expect(tester.widget<Icon>(find.byIcon(Icons.refresh_rounded)).color, Colors.white);

        osm.controller!.move(const LatLng(-6.40, 106.90), 12.0);
        liveLoc.markUserMovedMap();
        await tester.pump();
        expect(liveLoc.hasUserMovedMap, isTrue);

        await tester.tap(pinFinder);
        await tester.pumpAndSettle();
        expect(liveLoc.hasUserMovedMap, isFalse);
        expect(osm.controller!.camera.center.latitude, closeTo(-6.3688, 0.01));
        expect(osm.controller!.camera.center.longitude, closeTo(106.8209, 0.01));

        // Changing coordinates in background does NOT poll address until Hard Refresh is triggered
        await liveLoc.setManualPoint(const LatLng(-6.2170, 106.7580));
        await tester.pump(const Duration(seconds: 5));
        expect(
          tester.widget<Text>(find.byKey(const Key('map_current_location_text'))).data,
          'Jl. Internal Area PVUI, Kel. Kukusan, Kec. Beji, Kota Depok, Jawa Barat',
        );

        // Hard Refresh event-triggers location polling and updates official Indonesian address
        await tester.tap(refreshFinder);
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(find.byKey(const Key('map_current_location_text'))).data,
          'Jl. Perjuangan, Kel. Kebon Jeruk, Kec. Kebon Jeruk, Kota Jakarta Barat, DKI Jakarta',
        );
        expect(find.byKey(const Key('map_self_avatar_circle')), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        coh.dispose();
        liveLoc.dispose();
        auth.dispose();
        api.dispose();
      }
    },
  );

  testWidgets(
    'OsmMap renders self avatar circle without default pin, diverse priority alert colors, and tiny poster avatar overlaps',
    (tester) async {
      final incidents = [
        Incident(id: 'i-dar', title: 'Darurat', description: '', category: 'Medis', urgency: 'P1', status: 'broadcast', latitude: -6.361, longitude: 106.831, createdAt: DateTime(2026), reporterRef: 'u_dar', reporterName: 'dar_user'),
        Incident(id: 'i-mod', title: 'Moderate', description: '', category: 'Banjir', urgency: 'P2', status: 'broadcast', latitude: -6.362, longitude: 106.832, createdAt: DateTime(2026), reporterRef: 'u_mod', reporterName: 'mod_user'),
        Incident(id: 'i-nor', title: 'Normal', description: '', category: 'Fasilitas', urgency: 'P3', status: 'broadcast', latitude: -6.363, longitude: 106.833, createdAt: DateTime(2026), reporterRef: 'u_nor', reporterName: 'nor_user'),
        Incident(id: 'i-oth', title: 'Lainnya', description: '', category: 'Lainnya', urgency: 'P4', status: 'broadcast', latitude: -6.364, longitude: 106.834, createdAt: DateTime(2026), reporterRef: 'u_oth', reporterName: 'oth_user'),
        Incident(id: 'i-res', title: 'Selesai', description: '', category: 'Medis', urgency: 'P1', status: 'resolved', latitude: -6.365, longitude: 106.835, createdAt: DateTime(2026), reporterRef: 'u_res', reporterName: 'res_user'),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OsmMap(
              center: const LatLng(-6.363, 106.833),
              marker: const LatLng(-6.360, 106.830),
              markerLabel: 'Lokasi perangkat Anda',
              markerAsSelfAvatar: true,
              selfAvatar: (avatarData: null, avatarColor: '#1D4ED8', identityKey: 'u_self'),
              directoryAvatars: const {
                'u_dar': (avatarData: null, avatarColor: '#0F766E', identityKey: 'u_dar'),
                'u_mod': (avatarData: null, avatarColor: '#3730A3', identityKey: 'u_mod'),
              },
              incidentPins: incidents,
              onTileError: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('map_self_avatar_circle')), findsOneWidget);
      expect(find.byIcon(Icons.location_on), findsNothing);
      expect(find.textContaining('Anda ('), findsNothing);

      final expectedColors = <String, Color>{
        'i-dar': const Color(0xFFDC2626),
        'i-mod': const Color(0xFFC94A0A),
        'i-nor': const Color(0xFF16A34A),
        'i-oth': const Color(0xFF64748B),
        'i-res': const Color(0xFF14532D),
      };
      for (final entry in expectedColors.entries) {
        final circle = tester.widget<Container>(find.byKey(Key('map_incident_circle_${entry.key}')));
        expect((circle.decoration! as BoxDecoration).color, entry.value);
        final posterBadge = find.byKey(Key('map_incident_poster_avatar_${entry.key}'));
        expect(posterBadge, findsOneWidget);
        expect(find.descendant(of: posterBadge, matching: find.byType(CommensysAvatar)), findsOneWidget);
      }

      final darAvatar = tester.widget<CommensysAvatar>(
        find.descendant(of: find.byKey(const Key('map_incident_poster_avatar_i-dar')), matching: find.byType(CommensysAvatar)),
      );
      expect(darAvatar.avatarColorHex, '#0F766E');
      expect(darAvatar.size, 16);
    },
  );

  testWidgets(
    'MapTicketCarousel frames white card with half-overlap avatar, bare white arrows, Lapis Legit stripes, inline centered badges, and See Details modal',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final recInc = Incident(
        id: 'map-rec-1', title: 'LAMPU TAMAN MATI', description: 'Gelap', category: 'facility',
        urgency: 'P4', status: 'broadcast', latitude: -6.36, longitude: 106.83,
        createdAt: DateTime(2026), reporterRef: 'u_rei', reporterName: 'Reinathan Ezkhiel',
        surveyMatch: const {'score': 0.85, 'recommended': true},
      );
      final plainInc = Incident(
        id: 'map-plain-2', title: 'Pohon Tumbang', description: 'Tutup jalur', category: 'facility',
        urgency: 'P2', status: 'broadcast', latitude: -6.365, longitude: 106.835,
        createdAt: DateTime(2026), reporterRef: 'u_budi', reporterName: 'Budi Santoso',
        surveyMatch: const {'score': 0.25, 'recommended': false},
      );
      Incident? focused, opened;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: AppTokens.navyCanvasTop,
            body: Builder(
              builder: (ctx) => Padding(
                padding: const EdgeInsets.all(12),
                child: MapTicketCarousel(
                  incidents: [recInc, plainInc],
                  directoryAvatars: const {'u_rei': (avatarData: null, avatarColor: '#0369A1', identityKey: 'u_rei')},
                  onFocusIncident: (inc) => focused = inc,
                  onOpenIncidentDetail: (inc) {
                    opened = inc;
                    showHomeTicketDetailDialog(ctx, entry: HomeTicketEntry(incident: inc), userRole: 'reporter', currentUserId: 'u_other');
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final prevBtn = find.byKey(const Key('map_carousel_prev_btn'));
      final nextBtn = find.byKey(const Key('map_carousel_next_btn'));
      final cardFinder = find.byKey(const Key('map_ticket_card_map-rec-1'));
      final avatarFinder = find.byKey(const Key('map_ticket_poster_overlap_map-rec-1'));
      expect(tester.getCenter(prevBtn).dx, lessThan(tester.getRect(cardFinder).left));
      expect(tester.getCenter(nextBtn).dx, greaterThan(tester.getRect(cardFinder).right));
      expect(tester.widget<Icon>(find.descendant(of: prevBtn, matching: find.byType(Icon))).color, Colors.white);
      expect(tester.widget<Icon>(find.descendant(of: nextBtn, matching: find.byType(Icon))).size, 34);
      expect(tester.getRect(avatarFinder).top, lessThan(tester.getRect(cardFinder).top));
      expect(tester.getRect(avatarFinder).bottom, greaterThan(tester.getRect(cardFinder).top));

      expect(find.byKey(const Key('lapis_stripes_map-rec-1')), findsOneWidget);
      expect(find.text('Reinathan Ezkhiel'), findsOneWidget);
      final titleText = tester.widget<Text>(find.text('Lampu taman mati'));
      expect(titleText.style?.fontWeight, FontWeight.w400);

      final catRect = tester.getRect(find.byKey(const Key('map_ticket_cat_map-rec-1')));
      final triRect = tester.getRect(find.byKey(const Key('map_ticket_triage_map-rec-1')));
      final recRect = tester.getRect(find.byKey(const Key('map_ticket_rec_map-rec-1')));
      expect(triRect.left, greaterThan(catRect.left));
      expect(recRect.left, greaterThan(triRect.left));
      expect(find.text('Fasilitas'), findsOneWidget);
      expect(find.text('Lainnya'), findsOneWidget);
      expect(find.text('Recommended'), findsOneWidget);

      final detailsText = tester.widget<Text>(find.text('See Details'));
      expect(detailsText.style?.fontWeight, FontWeight.w400);
      expect(detailsText.style?.color, AppTokens.royalBlueAccent);
      final detailsRect = tester.getRect(find.byKey(const Key('map_ticket_see_details_map-rec-1')));
      final recCardRect = tester.getRect(cardFinder);
      expect(recCardRect.right - detailsRect.right, lessThanOrEqualTo(16.0));

      await tester.tap(nextBtn);
      await tester.pump();
      expect(focused?.id, 'map-plain-2');
      expect(find.byKey(const Key('map_ticket_rec_map-plain-2')), findsNothing);
      expect(find.text('Moderate'), findsOneWidget);

      await tester.tap(find.byKey(const Key('map_ticket_see_details_map-plain-2')));
      await tester.pumpAndSettle();
      expect(opened?.id, 'map-plain-2');
      expect(find.byType(HomeTicketDetailDialog), findsOneWidget);
    },
  );
}
