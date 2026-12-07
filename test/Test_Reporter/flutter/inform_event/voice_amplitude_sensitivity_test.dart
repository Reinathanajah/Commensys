import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:commencys/widgets/voice/voice_amplitude_normalizer.dart';
import 'package:commencys/widgets/voice/voice_report_dialog.dart';
import 'package:commencys/widgets/voice/voice_waveform_bar.dart';
import 'package:commencys/widgets/voice/voice_waveform_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../Test_Support/flutter/auth_report_fakes.dart';

List<double> _sineFrame(double amplitude, {int len = 512}) => List<double>.generate(
      len,
      (i) => amplitude * math.sin(2.0 * math.pi * i / 32.0),
    );

Future<int> _rasterSpanHeight(NavyRollingWavePainter painter) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  painter.paint(canvas, const Size(240, 112));
  final pic = recorder.endRecording();
  final img = await pic.toImage(240, 112);
  final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  var minY = 112;
  var maxY = -1;
  for (var x = 16; x < 224; x++) {
    for (var y = 0; y < 112; y++) {
      if (data.getUint8((y * 240 + x) * 4 + 3) > 120) {
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
  }
  img.dispose();
  pic.dispose();
  return maxY >= minY ? (maxY - minY) : 0;
}

void main() {
  test('VoiceAmplitudeNormalizer preserves wide linear contrast from silence to whisper, normal, and loud', () {
    final norm = VoiceAmplitudeNormalizer();

    double settleDb(double db, {int ticks = 6}) {
      var out = 0.0;
      for (var i = 0; i < ticks; i++) {
        out = norm.normalizeDb(db);
      }
      return out;
    }

    final silence = settleDb(-64.0);
    final soft = settleDb(-26.0);
    final normal = settleDb(-14.0);
    final loud = settleDb(-3.0);

    expect(silence, closeTo(VoiceAmplitudeNormalizer.minLevel, 0.01));
    expect(soft, inInclusiveRange(0.10, 0.35));
    expect(normal, greaterThan(soft + 0.25));
    expect(loud, greaterThan(normal + 0.25));
    expect(loud, greaterThanOrEqualTo(0.88));

    final backToSilence = settleDb(-64.0, ticks: 12);
    expect(backToSilence, lessThan(0.08));
  });

  test('VoiceAmplitudeNormalizer.normalizePcmFrame keeps soft whispers visibly smaller than loud speech', () {
    final norm = VoiceAmplitudeNormalizer();
    final quiet = norm.normalizePcmFrame(_sineFrame(0.001));
    final whisper = norm.normalizePcmFrame(_sineFrame(0.045));
    final normal = norm.normalizePcmFrame(_sineFrame(0.20));
    final loud = norm.normalizePcmFrame(_sineFrame(0.65));

    expect(quiet, closeTo(VoiceAmplitudeNormalizer.minLevel, 0.01));
    expect(whisper, inInclusiveRange(0.09, 0.30));
    expect(normal, greaterThan(whisper + 0.22));
    expect(loud, greaterThan(normal + 0.25));
    expect(loud, greaterThanOrEqualTo(0.85));
  });

  test('NavyRollingWavePainter renders real signed PCM trace with clear visual height growth from silence to loud', () async {
    final silentSpan = await _rasterSpanHeight(
      NavyRollingWavePainter(
        samples: List<double>.filled(64, 0.05),
        pcmTrace: List<double>.filled(64, 0.0),
        isActive: true,
        phaseShift: () => 0.0,
        navyColor: VoiceWaveformBar.waveNavyColor,
      ),
    );
    final softSpan = await _rasterSpanHeight(
      NavyRollingWavePainter(
        samples: List<double>.filled(64, 0.20),
        pcmTrace: _sineFrame(0.18, len: 64),
        isActive: true,
        phaseShift: () => 0.0,
        navyColor: VoiceWaveformBar.waveNavyColor,
      ),
    );
    final loudSpan = await _rasterSpanHeight(
      NavyRollingWavePainter(
        samples: List<double>.filled(64, 0.92),
        pcmTrace: _sineFrame(0.90, len: 64),
        isActive: true,
        phaseShift: () => 0.0,
        navyColor: VoiceWaveformBar.waveNavyColor,
      ),
    );

    expect(silentSpan, lessThanOrEqualTo(8));
    expect(softSpan, greaterThan(silentSpan + 8));
    expect(softSpan, lessThan(34));
    expect(loudSpan, greaterThan(softSpan * 2.5));
  });

  testWidgets('VoiceWaveformBar keeps rolling on repeated quiet ticks via sampleTickListenable without freezing', (tester) async {
    final amp = ValueNotifier<double>(0.05);
    final tick = ValueNotifier<int>(0);
    addTearDown(() {
      amp.dispose();
      tick.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceWaveformBar(
            isActive: true,
            normalizedAmplitude: 0.05,
            levelListenable: amp,
            sampleTickListenable: tick,
          ),
        ),
      ),
    );

    NavyRollingWavePainter currentPainter() {
      final cp = tester.widget<CustomPaint>(
        find.descendant(of: find.byKey(const Key('voice_rolling_wave_line')), matching: find.byType(CustomPaint)),
      );
      return cp.painter! as NavyRollingWavePainter;
    }

    amp.value = 0.92;
    tick.value += 1;
    await tester.pump();
    expect(currentPainter().samples.last, greaterThan(0.70));

    amp.value = 0.05;
    for (var i = 0; i < 70; i++) {
      tick.value += 1;
    }
    await tester.pump();

    expect(currentPainter().samples.every((s) => s < 0.08), isTrue);
  });

  testWidgets('VoiceReportDialog live waveform reacts dynamically to soft vs loud FakeAudioRecorder dB changes', (tester) async {
    final recorder = FakeAudioRecorder()..currentDb = -65.0;
    addTearDown(() => recorder.dispose());

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceReportDialog(
            recorder: recorder,
            onSubmittedWithAudioMime: (_, __, ___) {},
            onCanceled: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    NavyRollingWavePainter painter() => tester.widget<CustomPaint>(
          find.descendant(of: find.byKey(const Key('voice_rolling_wave_line')), matching: find.byType(CustomPaint)),
        ).painter! as NavyRollingWavePainter;

    final quietTail = painter().samples.last;
    expect(quietTail, lessThan(0.10));

    recorder.currentDb = -24.0;
    await tester.pump(const Duration(milliseconds: 250));
    final softTail = painter().samples.last;

    recorder.currentDb = -4.0;
    await tester.pump(const Duration(milliseconds: 250));
    final loudTail = painter().samples.last;

    expect(softTail, greaterThan(quietTail + 0.08));
    expect(softTail, lessThan(0.45));
    expect(loudTail, greaterThan(softTail + 0.40));
  });
}
