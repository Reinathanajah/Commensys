import 'package:flutter/material.dart';

import '../../../../theme/app_tokens.dart';
import 'home_stat_models.dart';
import 'home_stat_subcard.dart';
import 'home_stat_wave_chart.dart';

class HomeActivityStatsSection extends StatefulWidget {
  final HomeStatsData data;
  final VoidCallback onRefresh;
  const HomeActivityStatsSection({super.key, required this.data, required this.onRefresh});

  @override
  State<HomeActivityStatsSection> createState() => _HomeActivityStatsSectionState();
}

class _HomeActivityStatsSectionState extends State<HomeActivityStatsSection> {
  final GlobalKey _sectionKey = GlobalKey();
  ScrollPosition? _scrollPos;
  bool _wasVisible = false, _lazyActive = false;
  int _visitEpoch = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextPos = Scrollable.maybeOf(context)?.position;
    if (_scrollPos != nextPos) {
      _scrollPos?.removeListener(_checkViewportVisibility);
      _scrollPos = nextPos;
      _scrollPos?.addListener(_checkViewportVisibility);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkViewportVisibility());
  }

  @override
  void didUpdateWidget(HomeActivityStatsSection old) {
    super.didUpdateWidget(old);
    if (old.data.currentMonthIncidents != widget.data.currentMonthIncidents && widget.data.currentMonthIncidents > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkViewportVisibility());
    }
  }

  void _checkViewportVisibility() {
    if (!mounted) return;
    final scrollable = Scrollable.maybeOf(context);
    var inView = true;
    if (scrollable != null) {
      final box = _sectionKey.currentContext?.findRenderObject() as RenderBox?;
      final vpBox = scrollable.context.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || vpBox == null || !vpBox.hasSize) return;
      final top = box.localToGlobal(Offset.zero, ancestor: vpBox).dy;
      inView = (top + box.size.height) > 16.0 && top < vpBox.size.height - 16.0;
    }
    if (inView && !_wasVisible) {
      setState(() { _wasVisible = true; _lazyActive = true; _visitEpoch++; });
    } else if (!inView && _wasVisible) {
      setState(() { _wasVisible = false; _lazyActive = false; });
    }
  }

  @override
  void dispose() {
    _scrollPos?.removeListener(_checkViewportVisibility);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data, disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final hasChartData = data.currentMonthDays.isNotEmpty || data.months.isNotEmpty;
    final effectiveTarget = (_lazyActive || disableAnim) ? data.currentMonthIncidents : 0;

    return Column(
      key: const Key('home_activity_stats_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          key: _sectionKey,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white, borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppTokens.cardBorderSoft, width: 1.3),
            boxShadow: const [BoxShadow(color: AppTokens.navyCanvasMid, offset: Offset(0, 3.5)), BoxShadow(color: Color(0x180A1938), blurRadius: 12, offset: Offset(0, 4))],
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            const Text('Tren Bulan ini', style: TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 15, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
              TweenAnimationBuilder<double>(
                key: ValueKey<int>(_visitEpoch),
                duration: disableAnim ? Duration.zero : const Duration(milliseconds: 700),
                curve: Curves.easeOutCubic,
                tween: Tween<double>(begin: 0, end: effectiveTarget.toDouble()),
                builder: (_, val, __) => Text(
                  '${val.round()}', key: const Key('home_stats_total_count'),
                  style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 30, fontWeight: FontWeight.w800, height: 1.05, fontFeatures: [FontFeature.tabularFigures()]),
                ),
              ),
              const SizedBox(width: 8),
              const Flexible(child: Text('Kejadian', key: Key('home_stats_unit_label'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'Arial', color: Color(0xFF1D4ED8), fontSize: 13.5, fontWeight: FontWeight.w700))),
            ]),
            const SizedBox(height: 12),
            if (data.isLoading && !hasChartData)
              Semantics(liveRegion: true, container: true, child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Row(children: [
                  SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppTokens.royalBlueAccent)),
                  SizedBox(width: 10),
                  Expanded(child: Text('Memuat tren bulan ini...', style: TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 12))),
                ]),
              ))
            else if (data.errorMessage != null && !hasChartData)
              Semantics(liveRegion: true, container: true, child: Row(children: [
                Expanded(child: Text(data.errorMessage!, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.p1Text, fontSize: 12, fontWeight: FontWeight.w600))),
                TextButton(onPressed: widget.onRefresh, style: TextButton.styleFrom(minimumSize: const Size(44, 44)), child: const Text('Coba lagi', style: TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w700))),
              ]))
            else
              HomeStatWaveChart(days: data.currentMonthDays, peakDayTotal: data.currentMonthPeakDay, months: data.months, peakMonthTotal: data.peakMonthTotal, ready: !data.isLoading, lazyReady: _lazyActive || disableAnim, playTrigger: _visitEpoch),
          ]),
        ),
        const SizedBox(height: 12),
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: HomeStatSubcard(title: 'Laporan Saya', countLabel: '${data.totalRequests}', resolvedCountLabel: '${data.resolvedRequests}', icon: Icons.campaign_rounded, resolvedColor: const Color(0xFF1E293B))),
            const SizedBox(width: 10),
            Expanded(child: HomeStatSubcard(title: 'Aksi Relawan', countLabel: '${data.totalVolunteers}', resolvedCountLabel: '${data.resolvedVolunteers}', icon: Icons.volunteer_activism_rounded, resolvedColor: AppTokens.navyCanvasMid)),
          ]),
        ),
      ],
    );
  }
}
