import 'package:flutter/material.dart';

import '../../../../theme/app_tokens.dart';
import 'home_calendar_detail_pane.dart';
import 'home_calendar_grid_pane.dart';
import 'home_calendar_models.dart';

class HomeActivityCalendarSection extends StatefulWidget {
  final HomeCalendarData data;
  final VoidCallback onRefresh;
  final ValueChanged<HomeCalendarItem>? onItemTap;
  final DateTime? clockNow;

  const HomeActivityCalendarSection({
    super.key, required this.data, required this.onRefresh, this.onItemTap, this.clockNow,
  });

  @override
  State<HomeActivityCalendarSection> createState() => _HomeActivityCalendarSectionState();
}

class _HomeActivityCalendarSectionState extends State<HomeActivityCalendarSection> {
  late int _year, _month;
  late String _selectedDateKey;

  DateTime get _wibNow => toWibWallTime(widget.clockNow ?? DateTime.now());
  String get _wibTodayKey => toDateKeyFromUtc(widget.clockNow ?? DateTime.now());

  @override
  void initState() {
    super.initState();
    final now = _wibNow;
    _year = now.year;
    _month = now.month;
    _selectedDateKey = _wibTodayKey;
  }

  void _changeMonth(int nextYear, int nextMonth) {
    final now = _wibNow;
    if (!isCalendarMonthAllowed(nextYear, nextMonth, now)) return;
    final prefix = '$nextYear-${nextMonth.toString().padLeft(2, '0')}-';
    final hits = widget.data.daysByDate.keys.where((k) => k.startsWith(prefix)).toList()..sort((a, b) => b.compareTo(a));
    final fallbackKey = (nextYear == now.year && nextMonth == now.month) ? _wibTodayKey : '${prefix}01';
    setState(() {
      _year = nextYear;
      _month = nextMonth;
      _selectedDateKey = hits.isNotEmpty ? hits.first : fallbackKey;
    });
  }

  Widget _buildCounterLine({required Key key, required int count, required Color countColor, required String label}) {
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$count',
            style: TextStyle(fontFamily: 'Arial', color: countColor, fontSize: 13.5, fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
          TextSpan(
            text: ' $label',
            style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 13, fontWeight: FontWeight.w400),
          ),
        ],
      ),
      key: key,
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = _wibNow;
    return Container(
      key: const Key('home_activity_calendar_section'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppTokens.cardBorderSoft, width: 1.3),
        boxShadow: const [
          BoxShadow(color: AppTokens.navyCanvasMid, offset: Offset(0, 3.5)),
          BoxShadow(color: Color(0x180A1938), blurRadius: 12, offset: Offset(0, 4)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Row(
            children: [
              Icon(Icons.calendar_month_rounded, size: 18, color: AppTokens.royalBlueAccent),
              SizedBox(width: 8),
              Expanded(
                child: Text('Kalender Aktivitas', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 14, fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _buildCounterLine(key: const Key('home_calendar_report_counter'), count: widget.data.totalRequests, countColor: const Color(0xFFDC2626), label: 'Report'),
          const SizedBox(height: 2),
          _buildCounterLine(key: const Key('home_calendar_volunteer_counter'), count: widget.data.totalVolunteers, countColor: const Color(0xFF15803D), label: 'Volunteer'),
          const Divider(color: AppTokens.badgeIceTint, height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final grid = HomeCalendarGridPane(
                year: _year, month: _month, selectedDateKey: _selectedDateKey, nowRef: now, data: widget.data,
                onMonthChanged: _changeMonth, onDateSelected: (key) => setState(() => _selectedDateKey = key),
              );
              final detail = HomeCalendarDetailPane(
                selectedDateKey: _selectedDateKey, data: widget.data, onRetry: widget.onRefresh, onItemTap: widget.onItemTap,
              );
              if (constraints.maxWidth >= 620) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 11, child: grid),
                    Container(width: 1, height: 280, margin: const EdgeInsets.symmetric(horizontal: 14), color: AppTokens.badgeIceTint),
                    Expanded(flex: 9, child: ConstrainedBox(constraints: const BoxConstraints(maxHeight: 330), child: SingleChildScrollView(child: detail))),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  grid,
                  const Divider(color: AppTokens.badgeIceTint, height: 18),
                  ConstrainedBox(constraints: const BoxConstraints(maxHeight: 240), child: SingleChildScrollView(child: detail)),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
