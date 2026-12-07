import 'package:flutter/material.dart';

import '../../../../theme/app_tokens.dart';
import '../../account_modal/sos_account_stats.dart';
import 'home_calendar_day_cell.dart';
import 'home_calendar_models.dart';

class HomeCalendarGridPane extends StatelessWidget {
  static const double _cellH = 46.0;
  final int year, month;
  final String selectedDateKey;
  final DateTime nowRef;
  final HomeCalendarData data;
  final void Function(int year, int month) onMonthChanged;
  final ValueChanged<String> onDateSelected;

  const HomeCalendarGridPane({
    super.key, required this.year, required this.month, required this.selectedDateKey,
    required this.nowRef, required this.data, required this.onMonthChanged, required this.onDateSelected,
  });

  List<DateTime> _rollingMonths() => [
    for (int offset = 11; offset >= 0; offset--) DateTime(nowRef.year, nowRef.month - offset, 1),
  ];

  int _selectedIdx(int leading, int days) {
    final p = selectedDateKey.split('-');
    if (p.length != 3) return -1;
    final y = int.tryParse(p[0]), m = int.tryParse(p[1]), d = int.tryParse(p[2]);
    return (y == year && m == month && d != null && d >= 1 && d <= days) ? leading + d - 1 : -1;
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final daysInMonth = DateUtils.getDaysInMonth(year, month);
    final leading = DateTime(year, month, 1).weekday - 1;
    final rowCount = ((leading + daysInMonth) / 7).ceil();
    final todayKey = '${nowRef.year}-${nowRef.month.toString().padLeft(2, '0')}-${nowRef.day.toString().padLeft(2, '0')}';
    final selIdx = _selectedIdx(leading, daysInMonth);
    final prevM = DateTime(year, month - 1, 1), nextM = DateTime(year, month + 1, 1);
    final canPrev = isCalendarMonthAllowed(prevM.year, prevM.month, nowRef);
    final canNext = isCalendarMonthAllowed(nextM.year, nextM.month, nowRef);
    const labelStyle = TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 14.5, fontWeight: FontWeight.w400);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: PopupMenuButton<DateTime>(
                key: const Key('home_calendar_month_picker'),
                tooltip: 'Pilih bulan',
                color: Colors.white,
                surfaceTintColor: Colors.white,
                onSelected: (picked) => onMonthChanged(picked.year, picked.month),
                itemBuilder: (_) => [
                  for (final m in _rollingMonths())
                    PopupMenuItem<DateTime>(value: m, child: Text(indonesianMonths[m.month - 1], style: labelStyle.copyWith(fontSize: 13.5))),
                ],
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFE2E8F0))),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Flexible(child: Text(indonesianMonths[month - 1], maxLines: 1, overflow: TextOverflow.ellipsis, style: labelStyle)),
                      const SizedBox(width: 4),
                      const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: Color(0xFF475569)),
                    ]),
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            key: const Key('home_calendar_prev_btn'), tooltip: 'Bulan sebelumnya',
            onPressed: canPrev ? () => onMonthChanged(prevM.year, prevM.month) : null,
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            icon: Icon(Icons.chevron_left_rounded, size: 22, color: canPrev ? AppTokens.navyCanvasTop : const Color(0xFFCBD5E1)),
          ),
          IconButton(
            key: const Key('home_calendar_next_btn'), tooltip: 'Bulan berikutnya',
            onPressed: canNext ? () => onMonthChanged(nextM.year, nextM.month) : null,
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            icon: Icon(Icons.chevron_right_rounded, size: 22, color: canNext ? AppTokens.navyCanvasTop : const Color(0xFFCBD5E1)),
          ),
        ]),
        const SizedBox(height: 6),
        Row(children: [
          for (final w in ['S', 'S', 'R', 'K', 'J', 'S', 'M'])
            Expanded(child: Center(child: Text(w, style: const TextStyle(fontFamily: 'Arial', color: Color(0xFF64748B), fontSize: 11.5, fontWeight: FontWeight.w700)))),
        ]),
        const SizedBox(height: 4),
        LayoutBuilder(builder: (_, box) {
          final cellW = box.maxWidth / 7, barW = (cellW * 0.50).clamp(16.0, 28.0);
          final dur = disableAnim ? Duration.zero : const Duration(milliseconds: 220);
          return SizedBox(
            height: rowCount * _cellH,
            child: Stack(children: [
              Column(mainAxisSize: MainAxisSize.min, children: [
                for (int r = 0; r < rowCount; r++)
                  Row(children: List.generate(7, (c) {
                    final idx = r * 7 + c;
                    if (idx < leading || idx >= leading + daysInMonth) return const Expanded(child: SizedBox(height: _cellH));
                    final day = idx - leading + 1;
                    final key = '$year-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
                    final act = data.daysByDate[key];
                    return HomeCalendarDayCell(
                      day: day, dateKey: key, selected: key == selectedDateKey, isToday: key == todayKey,
                      hasRequest: act?.hasRequest ?? false, hasVolunteer: act?.hasVolunteer ?? false,
                      disableAnim: disableAnim, onTap: () => onDateSelected(key),
                    );
                  })),
              ]),
              if (selIdx >= 0)
                AnimatedPositioned(
                  key: const Key('home_calendar_selection_underline'),
                  duration: dur, curve: Curves.easeOutCubic,
                  left: (selIdx % 7) * cellW + (cellW - barW) / 2, top: (selIdx ~/ 7) * _cellH + 34.0,
                  width: barW, height: 3.0,
                  child: IgnorePointer(
                    child: AnimatedContainer(
                      key: const Key('home_calendar_selection_bar'),
                      duration: dur, curve: Curves.easeOutCubic,
                      decoration: BoxDecoration(
                        color: selectedDateKey == todayKey ? Colors.black : AppTokens.royalBlueAccent,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                ),
            ]),
          );
        }),
        const SizedBox(height: 8),
        const Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          CalendarLegendSquare(key: Key('home_calendar_legend_request'), color: Color(0xFFDC2626), label: 'Request Ticket'),
          SizedBox(height: 5),
          CalendarLegendSquare(key: Key('home_calendar_legend_volunteer'), color: Color(0xFF16A34A), label: 'Volunteer Ticket'),
        ]),
      ],
    );
  }
}
