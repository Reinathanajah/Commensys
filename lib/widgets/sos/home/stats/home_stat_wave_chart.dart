import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../theme/app_tokens.dart';
import 'home_stat_density_painter.dart';
import 'home_stat_models.dart';

class HomeStatWaveChart extends StatefulWidget {
  final List<HomeDayIncidentStat> days;
  final int peakDayTotal;
  final List<HomeMonthStat> months;
  final int peakMonthTotal;
  final bool ready;
  final bool lazyReady;
  final int playTrigger;

  const HomeStatWaveChart({
    super.key, this.days = const [], this.peakDayTotal = 0,
    required this.months, required this.peakMonthTotal, required this.ready,
    this.lazyReady = true, this.playTrigger = 0,
  });

  @override
  State<HomeStatWaveChart> createState() => _HomeStatWaveChartState();
}

class _HomeStatWaveChartState extends State<HomeStatWaveChart> with SingleTickerProviderStateMixin {
  static const double _plotHeight = 112.0, _topPad = 6.0, _axisWidth = 20.0;
  late final AnimationController _intro;
  bool _hasPlayed = false;

  @override
  void initState() {
    super.initState();
    _intro = AnimationController(vsync: this, duration: const Duration(milliseconds: 620));
  }

  void _syncIntro({bool forceReplay = false}) {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final canRun = widget.ready && widget.lazyReady && (widget.days.isNotEmpty || widget.months.isNotEmpty);
    if (!canRun) {
      if (!widget.lazyReady && _intro.value != 0.0) _intro.value = 0.0;
      return;
    }
    if (disableAnim) { _intro.value = 1.0; _hasPlayed = true; return; }
    if (forceReplay || !_hasPlayed) { _hasPlayed = true; _intro.forward(from: 0.0); }
  }

  @override
  void didChangeDependencies() { super.didChangeDependencies(); _syncIntro(); }

  @override
  void didUpdateWidget(HomeStatWaveChart old) {
    super.didUpdateWidget(old);
    final triggerChanged = old.playTrigger != widget.playTrigger && widget.playTrigger > 0;
    final wokeUp = (!old.lazyReady && widget.lazyReady) || (!old.ready && widget.ready);
    final dataArrived = old.days.isEmpty && widget.days.isNotEmpty;
    if (!widget.lazyReady && old.lazyReady) { _hasPlayed = false; _intro.value = 0.0; return; }
    if (triggerChanged || wokeUp || dataArrived) _syncIntro(forceReplay: true);
  }

  @override
  void dispose() { _intro.dispose(); super.dispose(); }

  Widget _yLabel(String label) => Text(
    label, maxLines: 1, textAlign: TextAlign.right,
    style: const TextStyle(fontFamily: 'Arial', fontSize: 8.5, color: Colors.black, fontWeight: FontWeight.w500, fontFeatures: [FontFeature.tabularFigures()]),
  );

  @override
  Widget build(BuildContext context) {
    if (widget.days.isEmpty && widget.months.isEmpty) return const SizedBox.shrink();
    if (widget.days.isEmpty) return _legacyMonthlyFallback();

    final yMax = math.max(20, widget.peakDayTotal);
    const usableH = _plotHeight - _topPad;
    final y15 = (_topPad + usableH * (1 - 15 / yMax) - 5).clamp(12.0, _plotHeight - 16.0);
    final totalDays = widget.days.length;
    final totalEvents = widget.days.fold<int>(0, (s, d) => s + d.count);

    return Semantics(
      label: 'Grafik garis kejadian harian bulan ini, total $totalEvents kejadian dari tanggal 1 sampai $totalDays',
      child: Column(key: const Key('home_stats_wave_chart'), crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
          height: _plotHeight,
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              width: _axisWidth,
              child: Stack(clipBehavior: Clip.none, children: [
                Positioned(top: 0, right: 4, child: _yLabel('$yMax')),
                Positioned(top: y15, right: 4, child: _yLabel('15')),
                Positioned(bottom: 0, right: 4, child: _yLabel('0')),
              ]),
            ),
            Expanded(
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _intro,
                  builder: (_, __) => CustomPaint(
                    painter: HomeStatDensityPainter(
                      days: widget.days, yMax: yMax, topPad: _topPad,
                      progress: widget.lazyReady ? Curves.easeOutCubic.transform(_intro.value) : 0.0,
                    ),
                  ),
                ),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 3),
        Padding(
          padding: const EdgeInsets.only(left: _axisWidth + 2.0),
          child: Row(children: [
            for (final d in widget.days)
              Expanded(child: Center(child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('${d.day}', maxLines: 1, softWrap: false, style: const TextStyle(fontFamily: 'Arial', fontSize: 7.5, color: Color(0xFF0F172A), fontWeight: FontWeight.w500, fontFeatures: [FontFeature.tabularFigures()])),
              ))),
          ]),
        ),
      ]),
    );
  }

  Widget _legacyMonthlyFallback() {
    return Row(key: const Key('home_stats_wave_chart'), children: [
      for (final m in widget.months)
        Expanded(child: InkWell(
          onTap: () {}, borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 44), child: Center(child: Text(m.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Arial', fontSize: 11, color: AppTokens.navyCanvasTop, fontWeight: FontWeight.w600)))),
        )),
    ]);
  }
}
