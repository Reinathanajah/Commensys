import 'package:commencys/widgets/sos/home/stats/home_activity_stats_section.dart';
import 'package:commencys/widgets/sos/home/stats/home_stat_density_painter.dart';
import 'package:commencys/widgets/sos/home/stats/home_stat_models.dart';
import 'package:commencys/widgets/sos/home/stats/home_stat_wave_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

HomeStatsData _sampleStats() => parseHomeStatsData({
      'user_summary': {
        'id': 'usr_n1',
        'username': 'nadia_md',
        'display_name': 'dr. Nadia',
        'role': 'volunteer',
        'verified': true,
        'profession': 'Dokter Ortopedi',
      },
      'current_month_key': '2026-11',
      'current_month_label': 'November 2026',
      'current_month_incidents': 27,
      'current_month_peak_day': 18,
      'current_month_days': [
        for (var d = 1; d <= 30; d++)
          {
            'day': d,
            'date_key': '2026-11-${d.toString().padLeft(2, '0')}',
            'label': '$d Nov 2026',
            'count': d == 1 ? 1 : (d == 9 ? 8 : (d == 15 ? 18 : 0)),
          },
      ],
      'total_activities': 5,
      'overall_completion_pct': 60,
      'total_requests': 2,
      'resolved_requests': 1,
      'request_delta_month': 1,
      'request_completion_pct': 50,
      'total_volunteers': 3,
      'resolved_volunteers': 2,
      'volunteer_delta_month': -1,
      'volunteer_completion_pct': 67,
      'peak_month_total': 3,
      'months': [
        {'month_key': '2026-11', 'label': 'Nov', 'full_label': 'Nov 2026', 'requests': 1, 'volunteers': 0, 'resolved': 0, 'total': 1},
      ],
    });

void main() {
  test('HomeStatDensityPainter scales color smoothly from grey (1 event) to deep navy (18-20 events)', () {
    expect(HomeStatDensityPainter.densityTopColor(1, 20), const Color(0xFF64748B));
    expect(HomeStatDensityPainter.densityTopColor(20, 20), const Color(0xFF0A1938));
    expect(HomeStatDensityPainter.densityTopColor(10, 20), isNot(const Color(0xFF64748B)));
  });

  testWidgets('HomeActivityStatsSection renders 0/15/20 axis, single-row 1..30 dates, count-up & lazy scroll replay', (tester) async {
    final scrollCtrl = ScrollController();
    addTearDown(scrollCtrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: const Color(0xFF0A1938),
          body: SingleChildScrollView(
            controller: scrollCtrl,
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                const SizedBox(height: 1100),
                HomeActivityStatsSection(data: _sampleStats(), onRefresh: () {}),
                const SizedBox(height: 1100),
              ],
            ),
          ),
        ),
      ),
    );
    // Offscreen: lazy load holds counter at 0 until scrolled into view.
    expect(tester.widget<Text>(find.byKey(const Key('home_stats_total_count'))).data, '0');

    scrollCtrl.jumpTo(950);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));
    final midVal = int.parse(tester.widget<Text>(find.byKey(const Key('home_stats_total_count'))).data!);
    expect(midVal, greaterThan(0));
    expect(midVal, lessThan(27));

    await tester.pumpAndSettle();
    expect(find.byType(HomeStatWaveChart), findsOneWidget);
    expect(find.text('Tren Bulan ini'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('home_stats_total_count'))).data, '27');
    expect(find.text('0'), findsAtLeastNWidgets(1));
    expect(find.text('15'), findsAtLeastNWidgets(1));
    expect(find.text('20'), findsAtLeastNWidgets(1));
    final chartFinder = find.byKey(const Key('home_stats_wave_chart'));
    final day1Y = tester.getCenter(find.descendant(of: chartFinder, matching: find.text('1'))).dy;
    final day30Y = tester.getCenter(find.descendant(of: chartFinder, matching: find.text('30'))).dy;
    expect((day1Y - day30Y).abs(), lessThan(2.0));
    expect(find.text('Selesai'), findsNWidgets(2));
    expect(find.textContaining('bln ini'), findsNothing);
    expect(find.textContaining('Koordinasi relawan'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    // Scroll back out and re-enter viewport -> counter & lines replay from 0.
    scrollCtrl.jumpTo(0);
    await tester.pump();
    scrollCtrl.jumpTo(950);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));
    final replayVal = int.parse(tester.widget<Text>(find.byKey(const Key('home_stats_total_count'))).data!);
    expect(replayVal, greaterThan(0));
    expect(replayVal, lessThan(27));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('home_stats_total_count'))).data, '27');
  });

  testWidgets('HomeActivityStatsSection renders error retry & fits 1..30 labels cleanly on 320px width', (tester) async {
    var retried = 0;
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: HomeActivityStatsSection(
              data: const HomeStatsData(errorMessage: 'Gagal memuat statistik.'),
              onRefresh: () => retried++,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Coba lagi'));
    expect(retried, 1);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: HomeActivityStatsSection(data: _sampleStats(), onRefresh: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final reqBox = tester.getRect(find.text('Laporan Saya'));
    final volBox = tester.getRect(find.text('Aksi Relawan'));
    expect(volBox.left, greaterThan(reqBox.right));
    expect((volBox.top - reqBox.top).abs(), lessThan(2.0));
  });
}
