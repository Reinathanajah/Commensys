import 'dart:convert';
import 'dart:typed_data';

import 'package:commencys/models/incident.dart';
import 'package:commencys/services/api_client.dart';
import 'package:commencys/services/audio/audio_prefetch_cache.dart';
import 'package:commencys/services/audio/incident_audio_player_service.dart';
import 'package:commencys/services/media/media_capture_types.dart';
import 'package:commencys/services/media/media_preupload_cache.dart';
import 'package:commencys/widgets/receipt/voice_note_player_tile.dart';
import 'package:commencys/widgets/receipt/voice_note_waveform.dart';
import 'package:commencys/widgets/sos/home/home_ticket_detail_dialog.dart';
import 'package:commencys/widgets/sos/home/home_ticket_entry.dart';
import 'package:commencys/widgets/sos/home/inform_event/inform_media_preview_boxes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../helpers/reporter_fakes.dart';

class _ZeroDurWebmAudioBackend extends FakeAudioBackend {
  @override
  Future<void> play(String url, {String? authorizationHeader}) async {
    if (throwOnPlay) throw StateError('Media stream 404');
    playedUrls.add(url);
  }
}

void main() {
  test(
    'IncidentAudioPlayerService single-active-player lock, pause/resume/seek/complete & error state',
    () async {
      final backend = FakeAudioBackend();
      final player = IncidentAudioPlayerService(backend: backend);

      await player.togglePlay(
        voiceId: 'v-a',
        url: 'http://127.0.0.1:8000/api/media/a.m4a',
        authorizationHeader: 'Bearer jwt',
      );
      expect(player.playingVoiceId, 'v-a');
      expect(player.isPlaying, isTrue);

      // Pause -> Resume same voice ID does not re-open URL
      await player.togglePlay(
        voiceId: 'v-a',
        url: 'http://127.0.0.1:8000/api/media/a.m4a',
      );
      expect(player.isPlaying, isFalse);
      await player.togglePlay(
        voiceId: 'v-a',
        url: 'http://127.0.0.1:8000/api/media/a.m4a',
      );
      expect(player.isPlaying, isTrue);
      expect(backend.pauseCount, 1);
      expect(backend.resumeCount, 1);

      // Switching to v-b stops v-a first (single active player)
      await player.togglePlay(
        voiceId: 'v-b',
        url: 'http://127.0.0.1:8000/api/media/b.m4a',
      );
      expect(player.playingVoiceId, 'v-b');
      expect(backend.stopCount, greaterThanOrEqualTo(2));

      // Seek + completion resets position and clears active ID
      await player.seek(const Duration(seconds: 5));
      expect(player.position, const Duration(seconds: 5));
      backend.emitComplete();
      await Future.delayed(Duration.zero);
      expect(player.isPlaying, isFalse);
      expect(player.playingVoiceId, isNull);

      // Error state surfaced cleanly
      backend.throwOnPlay = true;
      await player.togglePlay(
        voiceId: 'v-bad',
        url: 'http://127.0.0.1:8000/api/media/missing.m4a',
      );
      expect(player.errorMessage, contains('404'));
      expect(player.playingVoiceId, isNull);

      player.dispose();
    },
  );

  testWidgets(
    'HomeTicketDetailDialog displays stage, audio progress, null accuracy guard & local clock without WIB',
    (tester) async {
      final backend = FakeAudioBackend();
      final player = IncidentAudioPlayerService(backend: backend);
      final inc = Incident(
        id: 'rec-02',
        title: 'Kecelakaan Lalu Lintas',
        description: 'Butuh ambulans',
        category: 'accident',
        urgency: 'P1',
        status: 'accepted',
        latitude: -6.364,
        longitude: 106.831,
        createdAt: DateTime.utc(2026, 11, 14, 12, 5),
        isVoiceNote: true,
        voiceUrl: '/api/media/voice-02.wav',
        voiceDuration: '00:12',
        accuracyM: null,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeTicketDetailDialog(
              entry: HomeTicketEntry(incident: inc),
              userRole: 'reporter',
              audioPlayer: player,
            ),
          ),
        ),
      );

      final localCreated = inc.createdAt.toLocal();
      final expectedClock = '${localCreated.hour.toString().padLeft(2, '0')}:${localCreated.minute.toString().padLeft(2, '0')}';
      expect(find.text('Offered'), findsOneWidget);
      expect(find.text(expectedClock), findsOneWidget);
      expect(find.textContaining('WIB'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.textContaining('±'), findsNothing);

      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.pump();
      expect(backend.playedUrls.single, contains('/api/media/voice-02.wav'));
      final playButtonDecorated = find.descendant(
        of: find.ancestor(of: find.byIcon(Icons.pause), matching: find.byType(InkWell)),
        matching: find.byType(DecoratedBox),
      );
      expect(playButtonDecorated, findsNothing);

      backend.emitProgress(
        const Duration(seconds: 4),
        const Duration(seconds: 12),
      );
      await tester.pump();
      expect(find.text('00:04'), findsOneWidget);
      expect(find.textContaining(' / '), findsNothing);
      expect(tester.widget<Text>(find.text('00:04')).style?.color, Colors.black);

      final frac = tester.widget<FractionallySizedBox>(find.byType(FractionallySizedBox).first);
      expect(frac.widthFactor, closeTo(0.6, 0.001));

      final waveFinder = find.byType(VoiceNoteWaveformRow);
      expect(waveFinder, findsOneWidget);
      final box = tester.renderObject<RenderBox>(waveFinder);
      final center = box.localToGlobal(
        Offset(box.size.width * 0.5, box.size.height * 0.5),
      );
      await tester.tapAt(center);
      await tester.pump();
      expect(player.position.inSeconds, greaterThanOrEqualTo(5));

      await player.pause();
      await tester.pump();
      expect(find.text('00:12'), findsOneWidget);
      expect(find.textContaining(' / '), findsNothing);

      final parsed = Incident.fromMap({
        'id': 'inc-multi',
        'title': 'Kebakaran',
        'category': 'fire',
        'urgency': 'P1',
        'status': 'accepted',
        'accepted_by': 'vol-1',
        'accepted_volunteer_ids': ['vol-1', 'vol-2'],
        'offered_to': 'vol-1',
        'offered_to_list': ['vol-1', 'vol-3'],
        'idempotency_key': 'idem-multi-1',
        'latitude': -6.36,
        'longitude': 106.83,
        'created_at': '2026-11-14T12:00:00Z',
      });
      expect(parsed.acceptedVolunteers, ['vol-1', 'vol-2']);
      expect(parsed.offeredVolunteers, ['vol-1', 'vol-3']);
      expect(parsed.idempotencyKey, 'idem-multi-1');

      player.dispose();
    },
  );

  testWidgets(
    'InformPhotoPreviewBox and InformVoicePreviewBox stack without overlap and support tap/play/pause/seek',
    (tester) async {
      final backend = FakeAudioBackend();
      final player = IncidentAudioPlayerService(backend: backend);
      final pngBytes = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=');
      final photo = CapturedPhoto(path: 'p.png', bytes: pngBytes, base64Data: base64Encode(pngBytes), mimeType: 'image/png');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                InformPhotoPreviewBox(photo: photo, onRecrop: () {}, onRemove: () {}),
                const SizedBox(height: 10),
                InformVoicePreviewBox(
                  duration: '00:08',
                  voiceData: base64Encode([1, 2, 3, 4]),
                  voiceMimeType: 'audio/webm',
                  audioPlayer: player,
                  onRemove: () {},
                ),
              ],
            ),
          ),
        ),
      );

      final photoRect = tester.getRect(find.byKey(const Key('inform_photo_preview_box')));
      final voiceRect = tester.getRect(find.byKey(const Key('inform_voice_preview_box')));
      expect(photoRect.bottom, lessThanOrEqualTo(voiceRect.top));
      expect(find.text('00:08'), findsOneWidget);
      expect(tester.widget<Text>(find.text('00:08')).style?.color, Colors.black);

      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.pump();
      expect(player.isPlaying, isTrue);
      expect(backend.playedUrls.single, startsWith('data:audio/webm;base64,'));
      expect(find.byIcon(Icons.pause), findsOneWidget);

      backend.emitProgress(const Duration(seconds: 2), const Duration(seconds: 8));
      await tester.pump();
      final box = tester.renderObject<RenderBox>(find.byType(VoiceNoteWaveformRow));
      await tester.tapAt(box.localToGlobal(Offset(box.size.width * 0.5, box.size.height * 0.5)));
      await tester.pump();
      expect(player.position.inSeconds, greaterThanOrEqualTo(3));

      await tester.tap(find.byIcon(Icons.pause));
      await tester.pump();
      expect(player.isPlaying, isFalse);
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);

      player.dispose();
    },
  );

  test('AudioPrefetchCache & IncidentAudioPlayerService.prefetch serve instant RAM audio URI', () async {
    var fetchCount = 0;
    final cache = AudioPrefetchCache(
      fetcher: (uri, headers) async {
        fetchCount++;
        return (bytes: Uint8List.fromList([82, 73, 70, 70]), mimeType: 'audio/wav');
      },
    );
    final backend = FakeAudioBackend();
    final player = IncidentAudioPlayerService(backend: backend, prefetchCache: cache);

    await Future.wait([
      player.prefetch('http://127.0.0.1:8000/api/media/fast1', authorizationHeader: 'Bearer tok'),
      player.prefetch('http://127.0.0.1:8000/api/media/fast1', authorizationHeader: 'Bearer tok'),
    ]);
    expect(fetchCount, 1);
    expect(cache.cachedCount, 1);

    await player.togglePlay(
      voiceId: 'fast1',
      url: 'http://127.0.0.1:8000/api/media/fast1',
      authorizationHeader: 'Bearer tok',
    );
    expect(backend.playedUrls.single, startsWith('data:audio/wav;base64,'));
    player.dispose();
  });

  testWidgets('VoiceNoteWaveformRow supports idle drag, tap scrub, pause, resume, & WebM Duration.zero fallback', (tester) async {
    final backend = _ZeroDurWebmAudioBackend();
    final player = IncidentAudioPlayerService(backend: backend);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceNotePlayerTile(
            voiceId: 'vn-drag',
            voiceUrl: 'http://127.0.0.1:8000/api/media/vn-drag.webm',
            voiceDuration: '00:10',
            audioPlayer: player,
            lightSurface: true,
          ),
        ),
      ),
    );
    expect(find.text('00:10'), findsOneWidget);

    // Drag across idle waveform starts playback seamlessly from dragged position even with Duration.zero fallback
    final waveFinder = find.byType(VoiceNoteWaveformRow);
    final rect = tester.getRect(waveFinder);
    final gesture = await tester.startGesture(Offset(rect.left + rect.width * 0.42, rect.center.dy));
    await gesture.moveBy(const Offset(48, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(player.isPlaying, isTrue);
    expect(backend.playedUrls.single, contains('/api/media/vn-drag.webm'));
    expect(player.position.inSeconds, greaterThanOrEqualTo(4));

    // Pause keeps position, displays total duration, and resume continues cleanly
    await tester.tap(find.byIcon(Icons.pause));
    await tester.pump();
    expect(player.isPlaying, isFalse);
    expect(find.text('00:10'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.play_arrow));
    await tester.pump();
    expect(player.isPlaying, isTrue);
    expect(backend.resumeCount, 1);

    // Finish resets cleanly, and tapping waveform again plays cleanly from tapped point
    backend.emitComplete();
    await tester.pump();
    expect(player.isPlaying, isFalse);
    expect(find.text('00:10'), findsOneWidget);
    await tester.tapAt(rect.center);
    await tester.pump();
    expect(player.isPlaying, isTrue);
    expect(player.position.inSeconds, greaterThanOrEqualTo(3));

    player.dispose();
  });

  test('MediaPreuploadCache warms photo/voice and sends slim URL payload instead of duplicate base64', () async {
    final cache = MediaPreuploadCache();
    final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
    final photo = CapturedPhoto(path: 'p.png', bytes: png, base64Data: base64Encode(png), mimeType: 'image/png');
    final voiceB64 = base64Encode([82, 73, 70, 70]);

    var uploadCalls = 0;
    Map<String, dynamic>? postedIncident;
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      client: MockClient((req) async {
        final decoded = jsonDecode(req.body) as Map<String, dynamic>;
        if (req.url.path == '/api/media/upload') {
          uploadCalls++;
          expect(decoded.containsKey('data_base64'), isTrue);
          final hex = uploadCalls == 1 ? 'a' * 32 : 'b' * 32;
          return http.Response(jsonEncode({'url': '/api/media/$hex', 'media_id': hex}), 201);
        }
        postedIncident = decoded;
        return http.Response(jsonEncode({'id': 'inc-fast', ...decoded}), 201);
      }),
    );

    cache.warmPhoto(api, photo, 'Bearer tok');
    cache.warmVoice(api, voiceB64, 'audio/wav', 'Bearer tok');
    final ready = await cache.awaitReadyUrls(photo: photo, voiceData: voiceB64, voiceMimeType: 'audio/wav');
    expect(uploadCalls, 2);
    expect(ready.photoUrl, '/api/media/${'a' * 32}');
    expect(ready.voiceUrl, '/api/media/${'b' * 32}');

    await api.createIncident(
      title: 'Cepat', description: 'Uji', category: 'fire', latitude: -6.36, longitude: 106.82,
      locationSource: 'gps', severity: 'high', reporterName: 'wahibjosh',
      photoUrl: ready.photoUrl, voiceUrl: ready.voiceUrl, voiceDuration: '00:04',
      authorizationHeader: 'Bearer tok',
    );
    expect(postedIncident!['photo_url'], ready.photoUrl);
    expect(postedIncident!['voice_url'], ready.voiceUrl);
    expect(postedIncident!.containsKey('photo_data'), isFalse);
    expect(postedIncident!.containsKey('voice_data'), isFalse);
    api.dispose();
  });
}
