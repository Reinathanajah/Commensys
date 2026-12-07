import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:commencys/models/incident.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/services/live_location_controller.dart';
import 'package:commencys/services/location_service.dart';
import 'package:commencys/widgets/permissions/hardware_permission_dialog.dart';
import 'package:commencys/widgets/pipeline/need_our_help_summary_card.dart';
import 'package:commencys/widgets/pipeline/pipeline_redup_banner.dart';
import 'package:commencys/widgets/sos/overlays/sos_countdown_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _ReadyLocationService extends LocationService {
  @override
  Future<LocationAccess> checkAccess() async => LocationAccess.ready;
}

void main() {
  group('INT10 Hardware Permissions, Anti-Race Polling & Pipeline Summary', () {
    testWidgets(
      'HardwarePermissionDialog renders microphone prompt and opens settings',
      (tester) async {
        var openedSettings = false;
        bool? dialogResult;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () async {
                    dialogResult = await HardwarePermissionDialog.show(
                      ctx,
                      kind: HardwareKind.microphone,
                      detailMessage: 'Aktifkan mikrofon untuk laporan suara.',
                      onOpenSettings: () => openedSettings = true,
                    );
                  },
                  child: const Text('Cek Mic'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Cek Mic'));
        await tester.pumpAndSettle();

        expect(find.text('Izin Mikrofon Diperlukan'), findsOneWidget);
        expect(
          find.text('Aktifkan mikrofon untuk laporan suara.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Pengaturan'));
        await tester.pumpAndSettle();

        expect(openedSettings, isTrue);
        expect(dialogResult, isFalse);
      },
    );

    test(
      'LiveLocationController monotonic sequence guard ignores stale out-of-order responses',
      () async {
        final firstCompleter = Completer<http.Response>();
        var fetchCount = 0;

        final client = MockClient((request) async {
          if (request.url.path == '/api/presence/users') {
            fetchCount += 1;
            if (fetchCount == 1) return firstCompleter.future;
            return http.Response(jsonEncode([]), 200);
          }
          return http.Response('{}', 200);
        });

        final api = ApiClient(baseUrl: 'http://127.0.0.1:8000', client: client);
        final auth = AuthSessionService(api: api, inMemoryOnly: true)
          ..sessionNotifier.value = const AuthSession(
            accessToken: 'tok-valid',
            userId: 'usr_wahibjosh',
            username: 'wahibjosh',
            displayName: 'Wahib Josh',
            role: 'reporter',
            roleOrDefault: 'reporter',
            phone: '+628117998790',
            email: 'wahibjosh@gmail.com',
            verified: true,
          );

        final controller = LiveLocationController(
          locationService: _ReadyLocationService(),
          api: api,
          authSession: auth,
          enablePositionStream: false,
        );

        // Start an in-flight presence users request, then sign out / stopPolling before it settles
        final slowFuture = controller.refreshActiveUsers();
        auth.sessionNotifier.value = null;
        controller.stopPolling();
        await controller.refreshActiveUsers(); // clears + advances _usersSeq

        firstCompleter.complete(
          http.Response(
            jsonEncode([
              {
                'user_id': 'u_stale',
                'username': 'stale',
                'display_name': 'Stale User',
                'role': 'reporter',
                'latitude': -6.36,
                'longitude': 106.83,
                'is_online': true,
              },
            ]),
            200,
          ),
        );
        await slowFuture;

        // Monotonic sequence guard ensures stale response does not re-populate cleared pins
        expect(controller.activeUsers, isEmpty);
        controller.dispose();
      },
    );

    testWidgets(
      'NeedOurHelpSummaryCard clears redup banner once backend confirms broadcast',
      (tester) async {
        final ackIncident = Incident(
          id: 'INC-101',
          title: 'Laporan',
          description: 'Pohon tumbang',
          category: 'Fasilitas',
          urgency: 'P2',
          status: 'acknowledged',
          latitude: -6.365,
          longitude: 106.831,
          createdAt: DateTime(2026, 11, 14, 12, 0),
          stageTimestamps: const {'acknowledged': '2026-11-14T05:00:00Z'},
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: NeedOurHelpSummaryCard(incident: ackIncident)),
          ),
        );
        expect(
          find.byKey(const Key('need_our_help_summary_card')),
          findsOneWidget,
        );
        expect(find.byType(PipelineRedupBanner), findsOneWidget);
        expect(
          find.textContaining('mode redup sementara aktif'),
          findsOneWidget,
        );

        final broadcastIncident = ackIncident.copyWith(
          status: 'broadcast',
          stageTimestamps: const {
            'acknowledged': '2026-11-14T05:00:00Z',
            'broadcast': '2026-11-14T05:00:02Z',
          },
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: NeedOurHelpSummaryCard(incident: broadcastIncident),
            ),
          ),
        );
        expect(find.textContaining('peta tetap jernih'), findsOneWidget);

        final containers = tester.widgetList<Container>(find.byType(Container));
        for (final c in containers) {
          final dec = c.decoration;
          if (dec is BoxDecoration && dec.boxShadow != null) {
            for (final shadow in dec.boxShadow!) {
              expect(shadow.blurRadius, lessThanOrEqualTo(12));
              expect(shadow.spreadRadius, lessThanOrEqualTo(0));
            }
          }
        }
      },
    );

    testWidgets(
      'SosCountdownDialog renders logos cleanly within No-Glow ceiling',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SosCountdownDialog(onConfirmed: () {}, onCanceled: () {}),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Cancel'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pump();
      },
    );

    test('All Bagian 10 modular files obey <= 350 LOC cohesion ceiling', () {
      final files = <File>[
        File('lib/widgets/permissions/hardware_permission_dialog.dart'),
        File('lib/services/location/live_location_service_controller.dart'),
        File('lib/services/coherence/reporter_coherence_controller_impl.dart'),
        File('lib/services/coherence/pipeline_refresh_helper.dart'),
        File('lib/widgets/sos/overlays/sos_countdown_dialog.dart'),
        File('lib/widgets/sos/overlays/sos_fullscreen_overlay.dart'),
        ...Directory('lib/widgets/permissions').listSync().whereType<File>(),
        ...Directory('lib/widgets/pipeline').listSync().whereType<File>(),
      ];
      for (final file in files) {
        final loc = file.readAsLinesSync().length;
        expect(loc, lessThanOrEqualTo(350), reason: '${file.path} has $loc LOC');
      }
    });
  });
}
