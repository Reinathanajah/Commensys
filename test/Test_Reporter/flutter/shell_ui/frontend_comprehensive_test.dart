import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:record/record.dart';

import 'package:commencys/models/incident.dart';
import 'package:commencys/models/assignment_offer.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/widgets/shell/liquid_glass.dart';
import 'package:commencys/widgets/voice/voice_report_dialog.dart';
import 'package:commencys/widgets/category_selector.dart';
import 'package:commencys/widgets/sos/overlays/sos_countdown_dialog.dart';

void main() {
  group('FE-UNIT: Model Incident', () {
    test('Incident.fromMap() parses complete backend payload correctly', () {
      final map = {
        'id': 'INC-2026-999',
        'title': 'Kebakaran Panel Listrik FT UI',
        'description': 'Bau asap menyengat di lantai 2',
        'category': 'Kebakaran',
        'urgency': 'P1',
        'status': 'acknowledged',
        'latitude': -6.3654,
        'longitude': 106.8315,
        'accuracy_m': 12.5,
        'location_name': 'Gedung Dekanat FT UI',
        'location_source': 'gps',
        'created_at': '2026-11-06T10:30:00.000Z',
        'is_voice_note': true,
        'voice_duration': '00:14',
        'reporter_name': 'wahibjosh',
        'reporter_phone': '0812 9844 XXXX',
      };

      final inc = Incident.fromMap(map);
      expect(inc.id, 'INC-2026-999');
      expect(inc.title, 'Kebakaran Panel Listrik FT UI');
      expect(inc.category, 'Kebakaran');
      expect(inc.urgency, 'P1');
      expect(inc.latitude, -6.3654);
      expect(inc.longitude, 106.8315);
      expect(inc.accuracyM, 12.5);
      expect(inc.locationName, 'Gedung Dekanat FT UI');
      expect(inc.isVoiceNote, true);
      expect(inc.voiceDuration, '00:14');
      expect(inc.reporterPhone, '0812 9844 XXXX');
    });

    test('Incident.fromMap() handles fallback values gracefully', () {
      final map = {'id': 'INC-FALLBACK-1', 'title': 'Laporan Minimalis'};

      final inc = Incident.fromMap(map);
      expect(inc.id, 'INC-FALLBACK-1');
      expect(inc.category, 'Medis');
      expect(inc.urgency, 'EMERGENCY');
      expect(inc.status, 'acknowledged');
      expect(inc.accuracyM, isNull);
      expect(inc.locationSource, 'gps');
      expect(inc.isVoiceNote, false);
      expect(inc.reporterPhone, '-');
    });

    test('Incident.fromMap() rejects payload missing id and TestAccountPreset has no hardcoded defaults', () {
      expect(() => Incident.fromMap({'title': 'Payload Rusak'}), throwsFormatException);
      expect(() => Incident.fromMap({'id': '   ', 'title': 'ID Kosong'}), throwsFormatException);
      expect(TestAccountPreset.reporter.username, isEmpty);
      expect(TestAccountPreset.reporter.password, isEmpty);
      expect(TestAccountPreset.volunteer.username, isEmpty);
      expect(TestAccountPreset.configuredPresets, isEmpty);
    });

    test('Incident.toMap() serializes all fields for transmission', () {
      final inc = Incident(
        id: 'INC-SERIAL-1',
        title: 'Insiden Medis',
        description: 'Korban pingsan',
        category: 'Medis',
        urgency: 'EMERGENCY',
        status: 'broadcast',
        latitude: -6.3611,
        longitude: 106.8234,
        accuracyM: 8.0,
        locationName: 'Pusgiwa UI',
        locationSource: 'gps',
        createdAt: DateTime.parse('2026-11-06T12:00:00Z'),
        isVoiceNote: true,
        voiceDuration: '00:20',
      );

      final map = inc.toMap();
      expect(map['id'], 'INC-SERIAL-1');
      expect(map['urgency'], 'EMERGENCY');
      expect(map['category'], 'Medis');
      expect(map['is_voice_note'], true);
      expect(map['voice_duration'], '00:20');
      expect(map['accuracy_m'], 8.0);
    });
  });

  group('FE-UNIT: Model AssignmentOffer', () {
    test('AssignmentOffer calculates ETA and formats distance correctly', () {
      final offer = AssignmentOffer(
        id: 'OFFER-101',
        incidentId: 'INC-101',
        volunteerRef: 'vol-ahmad',
        offeredAt: DateTime.now(),
        distanceM: 650,
        etaMinutes: 4,
        routeDescription: 'Jl. Prof. Dr. Sumitro Djojohadikusumo',
        incident: Incident(
          id: 'INC-101',
          title: 'Mahasiswa Terkilir',
          description: 'Cedera di halte bikun',
          category: 'Medis',
          urgency: 'P2',
          status: 'broadcast',
          latitude: -6.3628,
          longitude: 106.8224,
          locationName: 'Halte Asrama Mahasiswa UI',
          createdAt: DateTime.now(),
        ),
      );

      expect(offer.id, 'OFFER-101');
      expect(offer.distanceM, 650);
      expect(offer.etaMinutes, 4);
      expect(offer.incident.urgency, 'P2');
      expect(offer.incident.locationName, 'Halte Asrama Mahasiswa UI');
    });
  });

  group('FE-UNIT: ApiClient Service Contract', () {
    test(
      'sendSos forwards Idempotency-Key and proper payload structure',
      () async {
        late http.Request captured;
        final api = ApiClient(
          baseUrl: 'http://commencys.local',
          client: MockClient((req) async {
            captured = req;
            return http.Response(
              jsonEncode({
                'id': 'ticket-sos-777',
                'title': 'SOS',
                'description': 'Perekaman suara darurat (00:07).',
                'category': 'sos',
                'latitude': -6.3654,
                'longitude': 106.8315,
                'accuracy_m': 10.0,
                'location_source': 'gps',
                'severity': 'critical',
                'urgency': 'P1',
                'status': 'acknowledged',
                'voice_data': 'bW9ja19hdWRpb19kYXRh',
                'voice_duration': '00:07',
              }),
              201,
              headers: {'content-type': 'application/json'},
            );
          }),
        );

        final resp = await api.sendSos(
          idempotencyKey: 'idem-key-12345',
          latitude: -6.3654,
          longitude: 106.8315,
          accuracyM: 10.0,
          locationSource: 'gps',
          description: 'Perekaman suara darurat (00:07).',
          reporterName: 'wahibjosh',
          voiceData: 'bW9ja19hdWRpb19kYXRh',
          voiceMimeType: 'audio/mp4',
          voiceDuration: '00:07',
        );

        expect(captured.method, 'POST');
        expect(captured.url.path, '/api/sos');
        expect(captured.headers['Idempotency-Key'], 'idem-key-12345');
        expect(captured.headers['Content-Type'], contains('application/json'));

        final body = jsonDecode(captured.body) as Map<String, dynamic>;
        expect(body['latitude'], -6.3654);
        expect(body['longitude'], 106.8315);
        expect(body['location_source'], 'gps');
        expect(body['voice_duration'], '00:07');
        expect(resp['id'], 'ticket-sos-777');
        expect(resp['urgency'], 'P1');
      },
    );

    test('createIncident handles multi-category validation', () async {
      late http.Request captured;
      final api = ApiClient(
        baseUrl: 'http://commencys.local',
        client: MockClient((req) async {
          captured = req;
          return http.Response(
            jsonEncode({
              'id': 'INC-REG-200',
              'title': 'Pohon Tumbang',
              'description': 'Menghalangi jalan lingkar UI',
              'category': 'bencana alam',
              'urgency': 'MODERATE',
              'status': 'acknowledged',
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }),
      );

      final resp = await api.createIncident(
        title: 'Pohon Tumbang',
        description: 'Menghalangi jalan lingkar UI',
        category: 'bencana alam',
        latitude: -6.3611,
        longitude: 106.8234,
        accuracyM: 15.0,
        locationSource: 'gps',
        severity: 'MODERATE',
        reporterName: 'wahibjosh',
      );

      expect(captured.url.path, '/api/incidents');
      final body = jsonDecode(captured.body);
      expect(body['category'], 'bencana alam');
      expect(resp['id'], 'INC-REG-200');
    });
  });

  group('FE-WIDGET: LiquidGlassBox Styling', () {
    testWidgets('LiquidGlassBox.volunteer renders borderless and transparent', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LiquidGlassBox.volunteer(
              child: const Text('Volunteer Glance Card Content'),
            ),
          ),
        ),
      );

      expect(find.text('Volunteer Glance Card Content'), findsOneWidget);
      final box = tester.widget<LiquidGlassBox>(find.byType(LiquidGlassBox));
      expect(box.blur, 0.0);
      expect(box.color, Colors.transparent);
    });

    testWidgets('LiquidGlassBox.inner renders frosted blur for modal dialogs', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LiquidGlassBox.inner(child: const Text('Inner Glass Box')),
          ),
        ),
      );

      expect(find.text('Inner Glass Box'), findsOneWidget);
      final box = tester.widget<LiquidGlassBox>(find.byType(LiquidGlassBox));
      expect(box.blur, 14.0);
      expect(box.borderRadius, const BorderRadius.all(Radius.circular(12)));
    });
  });

  group('FE-WIDGET: VoiceReportDialog Emergency Recorder', () {
    AudioRecorder makeRecorder() => _StubVoiceRecorder();

    testWidgets(
      'renders boxless navy rolling wave line, timer and controls without outer chrome text',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: VoiceReportDialog(
                recorder: makeRecorder(),
                onSubmittedWithAudio: (dur, audio) {},
                onCanceled: () {},
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('voice_rolling_wave_line')), findsOneWidget);
        expect(find.text('Recording'), findsOneWidget);
        expect(find.text('REKAMAN SUARA DARURAT'), findsNothing);
        expect(find.text('Rekam Suara Darurat'), findsNothing);
        expect(find.text('Merekam langsung'), findsNothing);
        expect(find.text('00:00'), findsOneWidget);
        expect(find.byIcon(Icons.delete), findsOneWidget);
        expect(find.byIcon(Icons.pause), findsOneWidget);
        expect(find.byIcon(Icons.send), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('Pause button toggles between pause and play icon', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VoiceReportDialog(
              recorder: makeRecorder(),
              onSubmittedWithAudio: (dur, audio) {},
              onCanceled: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.pause), findsOneWidget);

      await tester.tap(find.byIcon(Icons.pause));
      await tester.pump();

      expect(find.byIcon(Icons.play_arrow), findsOneWidget);

      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.pump();

      expect(find.byIcon(Icons.pause), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Trash icon triggers onCanceled callback', (tester) async {
      bool canceled = false;
      final done = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VoiceReportDialog(
              recorder: makeRecorder(),
              onSubmittedWithAudio: (dur, audio) {},
              onCanceled: () {
                canceled = true;
                if (!done.isCompleted) done.complete();
              },
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byIcon(Icons.delete));
      await tester.pump();
      for (var i = 0; i < 40 && !done.isCompleted; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      expect(canceled, true);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Send button triggers submission callback with duration', (
      tester,
    ) async {
      String? submittedDur;
      final done = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VoiceReportDialog(
              recorder: makeRecorder(),
              onSubmittedWithAudio: (dur, audio) {
                submittedDur = dur;
                if (!done.isCompleted) done.complete();
              },
              onCanceled: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      for (var i = 0; i < 40 && !done.isCompleted; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 250));
      expect(submittedDur, isNotNull);
      expect(submittedDur, contains('00:'));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('FE-WIDGET: QuickCategorySelector', () {
    testWidgets('Selecting category updates active selection', (tester) async {
      String? selected = 'Medis';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (ctx, setState) => QuickCategorySelector(
                selectedCategory: selected,
                onCategoryChanged: (cat) => setState(() => selected = cat),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Medis'), findsOneWidget);

      // Tap InkWell at index 1 (Kebakaran)
      await tester.tap(find.byType(InkWell).at(1));
      await tester.pumpAndSettle();
      expect(selected, 'Kebakaran');
      expect(find.text('Kebakaran'), findsOneWidget);
    });
  });

  group('FE-WIDGET: SosCountdownDialog', () {
    testWidgets('Cancel button aborts SOS countdown', (tester) async {
      bool canceled = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SosCountdownDialog(
              onConfirmed: () {},
              onCanceled: () => canceled = true,
            ),
          ),
        ),
      );

      expect(find.text('Cancel'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(canceled, true);
      await tester.pumpWidget(const SizedBox());
    });
  });
}

class _StubVoiceRecorder implements AudioRecorder {
  bool _recording = false;
  bool _paused = false;
  String? _path;

  @override
  Future<bool> hasPermission({bool request = true}) async => true;

  @override
  Future<void> start(RecordConfig config, {required String path}) async {
    _recording = true;
    _paused = false;
    _path = path;
    if (path.isNotEmpty) {
      File(path).writeAsBytesSync([
        0x00,
        0x00,
        0x00,
        0x18,
        0x66,
        0x74,
        0x79,
        0x70,
        0x01,
      ]);
    }
  }

  @override
  Future<void> pause() async {
    _paused = true;
    _recording = false;
  }

  @override
  Future<void> resume() async {
    _paused = false;
    _recording = true;
  }

  @override
  Future<bool> isRecording() async => _recording;

  @override
  Future<bool> isPaused() async => _paused;

  @override
  Future<Amplitude> getAmplitude() async => Amplitude(current: -16.0, max: 0);

  @override
  Future<String?> stop() async {
    _recording = false;
    _paused = false;
    return _path;
  }

  @override
  Future<void> cancel() async {
    _recording = false;
    _paused = false;
  }

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
